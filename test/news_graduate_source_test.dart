import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/core/network/news_client.dart';

void main() {
  test('研究生院官网列表解析标题、日期、绝对地址和稳定 id', () {
    const html = '''
<ul class="news_list list2">
  <li class="news n1 clearfix">
    <span class="news_title"><a href='/2026/1223/c9468a485082/page.htm' target='_blank' title='2026年辽苏研究生学术创新论坛在东北大学举行'>2026年辽苏研究生学术创新论坛在东北大学举行</a></span>
    <span class="news_meta">2026-12-23</span>
  </li>
  <li class="news n2 clearfix">
    <span class="news_title"><a href='/2026/1202/c9469a483956/page.htm' target='_blank'>关于做好&amp;测试 &quot;四六级&quot; 工作的通知</a></span>
    <span class="news_meta">2026-12-02</span>
  </li>
</ul>
''';
    final items = parseGraduateNewsItems(
      html,
      baseUrl: 'http://www.graduate.neu.edu.cn',
      cid: NewsClient.graduateSectionId,
    );

    expect(items, hasLength(2));
    expect(items.first.id, 'graduate-c9468a485082');
    expect(items.first.title, '2026年辽苏研究生学术创新论坛在东北大学举行');
    expect(items.first.publishTime, '2026-12-23');
    expect(items.first.cname, '研究生院');
    expect(items.first.desc, isEmpty);
    expect(
      items.first.url,
      'http://www.graduate.neu.edu.cn/2026/1223/c9468a485082/page.htm',
    );
    expect(items.last.id, 'graduate-c9469a483956');
    expect(items.last.title, '关于做好&测试 "四六级" 工作的通知');
  });

  test('研究生院官网列表解析分页总数', () {
    const html = '''
<span class="per_page">每页&nbsp;<em class="per_count">14</em>&nbsp;记录&nbsp;</span>
<span class="all_count">总共&nbsp;<em class="all_count">1,340</em>&nbsp;记录&nbsp;</span>
''';
    expect(parseGraduateNewsTotal(html), 1340);
    expect(parseGraduateNewsTotal('<div>无分页</div>'), isNull);
  });
}
