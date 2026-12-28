import 'plugin_models.dart';

const shuttleBusPluginId = 'shuttle_bus';

// Native entry owned by the app, independent of downloaded plugin manifests.
final shuttleBusPlugin = PluginManifest.fromJson(const {
  'id': shuttleBusPluginId,
  'name': '校车预约',
  'description': '南湖/浑南学生班车时刻倒计时、在线预约与乘车记录',
  'version': '1.0.0',
  'rendererVersion': 1,
  'icon': {'type': 'material', 'value': 'directions_bus'},
  'card': {'title': '校车', 'subtitle': '时刻倒计时 / 预约乘车'},
  'startPage': 'home',
  'pages': {
    'home': {'title': '校车预约', 'body': []},
  },
  'enabled': 1,
})!;
