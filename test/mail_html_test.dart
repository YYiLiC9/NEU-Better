import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/features/mail/mail_format.dart';
import 'package:neu_better_pro/features/mail/mail_html.dart';

void main() {
  group('formatMailSenderName / 地址解析', () {
    test('解析带引号与尖括号的姓名', () {
      expect(formatMailSenderName('"教务处" <jwc@neu.edu.cn>'), '教务处');
      expect(formatMailSenderName('张老师 <zhang@neu.edu.cn>'), '张老师');
      expect(formatMailSenderName('stu123@neu.edu.cn'), 'stu123@neu.edu.cn');
      expect(formatMailSenderName('   '), '未知发件人');
    });

    test('提取邮箱与拆分收件人', () {
      expect(extractMailAddress('"李老师" <li@neu.edu.cn>'), 'li@neu.edu.cn');
      expect(splitMailAddresses('"张, 三" <zs@neu.edu.cn>, lisi@neu.edu.cn'), [
        '"张, 三" <zs@neu.edu.cn>',
        'lisi@neu.edu.cn',
      ]);
    });

    test('头像首字', () {
      expect(mailSenderAvatarLabel('"教务处" <jwc@neu.edu.cn>'), '教');
      expect(mailSenderAvatarLabel('NEU Mail'), 'N');
    });
  });

  group('parseMailHtml', () {
    test('去除样式脚本与注释，合并相邻同格式文本', () {
      final blocks = parseMailHtml('''
        <html><head><style>.x{color:red}</style><title>标题</title></head>
        <body><!-- 注释 --><div class="x">第一段<span style="color:blue">合并</span></div>
        <p>第二段 &amp; <b>加粗</b></p></body></html>
      ''');
      expect(blocks, hasLength(2));
      final firstTexts = blocks[0].spans.map((s) => s.text).join();
      expect(firstTexts, '第一段合并');
      expect(firstTexts, isNot(contains('red')));
      final pSpans = blocks[1].spans;
      expect(pSpans.map((s) => s.text).join(), '第二段 & 加粗');
      expect(pSpans.last.bold, isTrue);
    });

    test('链接仅保留 http/https/mailto，相对链接按邮箱域解析', () {
      final blocks = parseMailHtml(
        '<p><a href="/coremail/x?a=1&amp;b=2">查看</a>'
        '<a href="javascript:alert(1)">坏链接</a>'
        '<a href="mailto:a@b.cn">邮箱</a></p>',
      );
      final spans = blocks.single.spans;
      final links = spans.where((s) => s.href != null).toList();
      expect(links, hasLength(2));
      expect(links.first.href, 'https://mails.neu.edu.cn/coremail/x?a=1&b=2');
      expect(links.last.href, 'mailto:a@b.cn');
      expect(spans.map((s) => s.text).join(), contains('坏链接'));
    });

    test('列表有序序号与无序圆点', () {
      final blocks = parseMailHtml(
        '<ul><li>甲</li><li>乙</li></ul><ol><li>第一</li><li>第二</li></ol>',
      );
      expect(blocks, hasLength(4));
      expect(blocks[0].marker, '•');
      expect(blocks[2].marker, '1.');
      expect(blocks[3].marker, '2.');
    });

    test('表格行用竖线分隔单元格', () {
      final blocks = parseMailHtml(
        '<table><tr><th>课程</th><th>时间</th></tr>'
        '<tr><td>数学</td><td>周一</td></tr></table>',
      );
      expect(blocks, hasLength(2));
      expect(blocks[0].spans.map((s) => s.text).join(), '课程  |  时间');
      expect(blocks[1].spans.map((s) => s.text).join(), '数学  |  周一');
    });

    test('图片解析与 cid 跳过', () {
      final blocks = parseMailHtml(
        '<p>前文</p><img src="/coremail/img.png"><img src="cid:logo123">',
      );
      final images = blocks
          .where((b) => b.kind == MailBlockKind.image)
          .toList();
      expect(images, hasLength(1));
      expect(images.single.url, 'https://mails.neu.edu.cn/coremail/img.png');
    });

    test('嵌套 div 不产生空段落', () {
      final blocks = parseMailHtml('<div><div>内容</div></div><div><br></div>');
      expect(blocks, hasLength(1));
      expect(blocks.single.spans.single.text, '内容');
    });
  });
}
