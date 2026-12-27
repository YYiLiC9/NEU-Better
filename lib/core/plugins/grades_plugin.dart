import 'plugin_models.dart';

const gradesPluginId = 'grades';

// Native entry owned by the app, independent of downloaded plugin manifests.
final gradesPlugin = PluginManifest.fromJson(const {
  'id': gradesPluginId,
  'name': '课程成绩',
  'description': '通过新研究生教务系统查看已选课程成绩、学分与均分统计',
  'version': '1.0.0',
  'rendererVersion': 1,
  'icon': {'type': 'material', 'value': 'school'},
  'card': {'title': '成绩', 'subtitle': '课程成绩 / 学分均分'},
  'startPage': 'home',
  'pages': {
    'home': {'title': '课程成绩', 'body': []},
  },
  'enabled': 1,
})!;
