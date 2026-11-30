import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:neu_better_pro/features/home/home_card_layout.dart';
import 'package:neu_better_pro/features/home/home_layout_store.dart';
import 'package:neu_better_pro/features/home/home_page.dart'
    show HomeCardGallery;

void main() {
  test('spanOf maps sizes to rows/cols', () {
    expect(spanOf(HomeCardSize.s1x1), (1, 1));
    expect(spanOf(HomeCardSize.s2x2), (2, 2));
    expect(spanOf(HomeCardSize.s2x4), (2, 4));
  });

  test('nextSizeOf cycles 1x1 -> 2x2 -> 2x4 -> 1x1', () {
    expect(nextSizeOf(HomeCardSize.s1x1), HomeCardSize.s2x2);
    expect(nextSizeOf(HomeCardSize.s2x2), HomeCardSize.s2x4);
    expect(nextSizeOf(HomeCardSize.s2x4), HomeCardSize.s1x1);
  });

  test('defaultHomeCards order and all 2x2', () {
    final cards = defaultHomeCards();
    expect(cards.map((c) => c.id).toList(), ['dorm', 'notify', 'mail']);
    expect(cards.every((c) => c.size == HomeCardSize.s2x2), isTrue);
  });

  test('packHomeCards fixed unit computes dynamic columns (wide)', () {
    final cards = List<HomeCardLayout>.generate(
      8,
      (index) => HomeCardLayout(id: 'card$index', size: HomeCardSize.s1x1),
    );
    final pack = packHomeCards(cards, 809, unit: 88);
    // ((809 + 12) / (88 + 12)).floor = 8 列
    expect(pack.columns, 8);
    expect(pack.unit, closeTo((809 - 7 * 12) / 8, 0.001));
    expect(pack.usedWidth, closeTo(809, 0.001));
    final dorm = pack.cards.first;
    expect(dorm.left, 0);
    expect(dorm.top, 0);
    expect(dorm.width, closeTo(pack.unit, 0.001));
    expect(pack.totalHeight, closeTo(pack.unit, 0.001));
  });

  test('packHomeCards fixed unit clamps to >= 4 columns (narrow)', () {
    final pack = packHomeCards(defaultHomeCards(), 484, unit: 88);
    expect(pack.columns, 4);
    expect(pack.usedWidth, closeTo(484, 0.001));
  });

  test('packHomeCards caps the desktop grid at twelve columns', () {
    final cards = List<HomeCardLayout>.generate(
      24,
      (index) => HomeCardLayout(id: 'card$index', size: HomeCardSize.s1x1),
    );
    final elevenUnits = packHomeCards(cards, 1180, unit: homeGridUnit);
    final twelveUnits = packHomeCards(
      cards,
      homeGridMaxContentWidth,
      unit: homeGridUnit,
    );
    final oversized = packHomeCards(cards, 4000, unit: homeGridUnit);

    expect(homeGridMaxContentWidth, closeTo(1188, 0.001));
    expect(elevenUnits.columns, 11);
    expect(twelveUnits.columns, homeGridMaxColumns);
    expect(twelveUnits.usedWidth, closeTo(homeGridMaxContentWidth, 0.001));
    expect(oversized.columns, homeGridMaxColumns);
  });

  test('packHomeCards fills shared width and adds units as it grows', () {
    final defaultPack = packHomeCards(
      const <HomeCardLayout>[
        HomeCardLayout(id: 'dorm', size: HomeCardSize.s2x4),
        HomeCardLayout(id: 'mail', size: HomeCardSize.s2x4),
      ],
      788,
      unit: 88,
    );
    expect(defaultPack.columns, 8);
    expect(defaultPack.usedWidth, closeTo(788, 0.001));
    expect(defaultPack.cards[0].left, 0);
    expect(defaultPack.cards[1].left, closeTo(4 * 88 + 4 * 12, 0.001));
    expect(
      defaultPack.cards[1].left + defaultPack.cards[1].width,
      closeTo(defaultPack.usedWidth, 0.001),
    );

    final widePack = packHomeCards(
      List<HomeCardLayout>.generate(
        5,
        (index) => HomeCardLayout(id: 'card$index', size: HomeCardSize.s2x2),
      ),
      1180,
      unit: 88,
    );
    expect(widePack.columns, greaterThan(defaultPack.columns));
    expect(widePack.usedWidth, closeTo(1180, 0.001));
  });

  test('packHomeCards lays out the default three cards on one full row', () {
    final pack = packHomeCards(defaultHomeCards(), 788, unit: 88);

    expect(pack.columns, 6);
    expect(pack.usedWidth, closeTo(788, 0.001));
    expect(pack.cards.map((card) => card.top), everyElement(0));
    expect(
      pack.cards.last.left + pack.cards.last.width,
      closeTo(pack.usedWidth, 0.001),
    );
  });

  test('packHomeCards allows two 1x1 cards to stack vertically', () {
    const cards = <HomeCardLayout>[
      HomeCardLayout(id: 'dorm', size: HomeCardSize.s1x1),
      HomeCardLayout(id: 'news', size: HomeCardSize.s1x1, row: 1, col: 0),
      HomeCardLayout(id: 'mail', size: HomeCardSize.s2x2),
      HomeCardLayout(id: 'notify', size: HomeCardSize.s2x2),
    ];
    final pack = packHomeCards(cards, 788, unit: 88);
    final dorm = pack.cards.firstWhere((card) => card.id == 'dorm');
    final news = pack.cards.firstWhere((card) => card.id == 'news');
    final mail = pack.cards.firstWhere((card) => card.id == 'mail');

    expect(dorm.row, 0);
    expect(dorm.col, 0);
    expect(news.row, 1);
    expect(news.col, 0);
    expect(news.left, closeTo(dorm.left, 0.001));
    expect(news.top, greaterThan(dorm.top));
    expect(mail.row, 0);
    expect(mail.col, 1);
  });

  test('packHomeCards falls back when an explicit slot is occupied', () {
    const cards = <HomeCardLayout>[
      HomeCardLayout(id: 'dorm', size: HomeCardSize.s1x1),
      HomeCardLayout(id: 'news', size: HomeCardSize.s1x1, row: 0, col: 0),
    ];
    final pack = packHomeCards(cards, 484, unit: 88);
    final news = pack.cards.firstWhere((card) => card.id == 'news');

    expect(news.row, 0);
    expect(news.col, 1);
  });

  test('resolveHomeCardDropCell accepts the empty cell below a 1x1 card', () {
    const cards = <HomeCardLayout>[
      HomeCardLayout(id: 'dorm', size: HomeCardSize.s1x1),
      HomeCardLayout(id: 'news', size: HomeCardSize.s1x1),
      HomeCardLayout(id: 'mail', size: HomeCardSize.s2x2),
      HomeCardLayout(id: 'notify', size: HomeCardSize.s2x2),
      HomeCardLayout(id: 'network', size: HomeCardSize.s2x2),
    ];
    final pack = packHomeCards(cards, 788, unit: 88);
    final step = pack.unit + homeGridGap;

    final vertical = resolveHomeCardDropCell(
      pack,
      'news',
      Offset(step * 0.5, step * 1.5),
    );
    expect(vertical, (row: 1, col: 0));

    final occupied = resolveHomeCardDropCell(
      pack,
      'news',
      Offset(step * 2.5, step * 0.5),
    );
    expect(occupied, isNull);

    final current = resolveHomeCardDropCell(
      pack,
      'news',
      Offset(step * 1.5, step * 0.5),
    );
    expect(current, isNull);
  });

  test(
    'packHomeCards drops unused trailing columns and fills the widest row',
    () {
      final cards = List<HomeCardLayout>.generate(
        5,
        (index) => HomeCardLayout(id: 'card$index', size: HomeCardSize.s2x2),
      );
      final pack = packHomeCards(cards, 936, unit: 88);

      // 936px 可估算出 9 单位，但 4 张 2×2 只用 8 列；裁掉空列后
      // 第一行正好铺满共享内容宽度。
      expect(pack.columns, 8);
      expect(pack.usedWidth, closeTo(936, 0.001));
      expect(
        pack.cards[3].left + pack.cards[3].width,
        closeTo(pack.usedWidth, 0.001),
      );
    },
  );

  test('packHomeCards mobile columns scale equally', () {
    final pack = packHomeCards(defaultHomeCards(), 484, columns: 4);
    expect(pack.columns, 4);
    expect(pack.unit, closeTo((484 - 12 * 3) / 4, 0.001));
    expect(pack.usedWidth, closeTo(484, 0.001));
  });

  test('packHomeCards empty list has zero height', () {
    final pack = packHomeCards(const [], 400, unit: 88);
    expect(pack.cards, isEmpty);
    expect(pack.totalHeight, 0);
  });

  test('HomeLayoutStore round-trips and preserves explicit order', () async {
    final dir = await Directory.systemTemp.createTemp('home_layout_test_');
    final file = File('${dir.path}/home_layout.json');
    final store = HomeLayoutStore(candidates: [file]);

    final cards = <HomeCardLayout>[
      const HomeCardLayout(id: 'dorm', size: HomeCardSize.s2x2),
      const HomeCardLayout(id: 'notify', size: HomeCardSize.s1x1),
      const HomeCardLayout(id: 'mail', size: HomeCardSize.s2x4, row: 2, col: 3),
    ];
    await store.save(cards);
    final read = await store.read();
    expect(read.map((c) => '${c.id}:${c.size.name}').toList(), [
      'dorm:s2x2',
      'notify:s1x1',
      'mail:s2x4',
    ]);
    expect(read[2].row, 2);
    expect(read[2].col, 3);
    await dir.delete(recursive: true);
  });

  test('HomeLayoutStore strictly keeps file ids (no auto re-add)', () async {
    final dir = await Directory.systemTemp.createTemp('home_layout_test2_');
    final file = File('${dir.path}/home_layout.json');
    await file.writeAsString(
      '{"order":["notify","mail"],"sizes":{"notify":"s2x2"}}',
    );
    final store = HomeLayoutStore(candidates: [file]);
    final read = await store.read();
    expect(read.map((c) => c.id).toList(), ['notify', 'mail']);
    expect(read.first.size, HomeCardSize.s2x2);
    expect(read.last.size, HomeCardSize.s1x1);
    await dir.delete(recursive: true);
  });

  test('HomeLayoutStore treats empty order as legal empty layout', () async {
    final dir = await Directory.systemTemp.createTemp('home_layout_test3_');
    final file = File('${dir.path}/home_layout.json');
    await file.writeAsString('{"order":[],"sizes":{}}');
    final store = HomeLayoutStore(candidates: [file]);
    final read = await store.read();
    expect(read, isEmpty);
    await dir.delete(recursive: true);
  });

  test('HomeLayoutStore ignores unknown ids and does not refill', () async {
    final dir = await Directory.systemTemp.createTemp('home_layout_test4_');
    final file = File('${dir.path}/home_layout.json');
    await file.writeAsString(
      '{"order":["ghost","dorm"],"sizes":{"ghost":"s2x2"}}',
    );
    final store = HomeLayoutStore(candidates: [file]);
    final read = await store.read();
    expect(read.map((c) => c.id).toList(), ['dorm']);
    expect(read.first.size, HomeCardSize.s1x1);
    await dir.delete(recursive: true);
  });

  test(
    'HomeLayoutStore v2 shrinks legacy oversized builtin cards once',
    () async {
      final dir = await Directory.systemTemp.createTemp('home_layout_test_v2_');
      final file = File('${dir.path}/home_layout.json');
      await file.writeAsString(
        '{"order":["dorm","notify","mail","library"],'
        '"sizes":{"dorm":"s2x4","notify":"s1x1","mail":"s2x4",'
        '"library":"s2x4"}}',
      );
      final store = HomeLayoutStore(candidates: [file]);
      final allowed = <String>{'dorm', 'notify', 'mail', 'library'};

      final read = await store.read(allowedIds: allowed);
      expect(read.map((c) => '${c.id}:${c.size.name}').toList(), [
        'dorm:s2x2',
        'notify:s1x1',
        'mail:s2x2',
        'library:s2x4',
      ]);

      final persisted =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      expect(persisted['version'], 3);
      expect(persisted['positions'], isEmpty);

      final reread = await store.read(allowedIds: allowed);
      expect(
        reread.map((c) => '${c.id}:${c.size.name}').toList(),
        read.map((c) => '${c.id}:${c.size.name}').toList(),
      );
      await dir.delete(recursive: true);
    },
  );

  test('HomeLayoutStore falls back to default on corrupt file', () async {
    final dir = await Directory.systemTemp.createTemp('home_layout_test5_');
    final file = File('${dir.path}/home_layout.json');
    await file.writeAsString('not json at all');
    final store = HomeLayoutStore(candidates: [file]);
    final read = await store.read();
    expect(read.map((c) => c.id).toList(), ['dorm', 'notify', 'mail']);
    expect(read.every((c) => c.size == HomeCardSize.s2x2), isTrue);
    await dir.delete(recursive: true);
  });

  test(
    'HomeLayoutStore filters ids to allowedIds (installed plugins)',
    () async {
      final dir = await Directory.systemTemp.createTemp('home_layout_test6_');
      final file = File('${dir.path}/home_layout.json');
      await file.writeAsString(
        '{"order":["dorm","library","mail"],"sizes":{"library":"s2x2"}}',
      );
      final store = HomeLayoutStore(candidates: [file]);
      final allowed = <String>{'dorm', 'mail', 'library'};
      final read = await store.read(allowedIds: allowed);
      expect(read.map((c) => c.id).toList(), ['dorm', 'library', 'mail']);
      expect(read[1].size, HomeCardSize.s2x2);

      final narrow = await store.read(allowedIds: <String>{'dorm', 'mail'});
      expect(narrow.map((c) => c.id).toList(), ['dorm', 'mail']);
      await dir.delete(recursive: true);
    },
  );

  testWidgets('card gallery disables added cards and adds missing', (
    tester,
  ) async {
    String? added;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HomeCardGallery(
            cards: const <HomeCardLayout>[
              HomeCardLayout(id: 'dorm', size: HomeCardSize.s1x1),
            ],
            onBack: () {},
            onAdd: (id) => added = id,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('余额中心'), findsWidgets);
    expect(find.text('已添加'), findsOneWidget);
    expect(find.text('添加'), findsNWidgets(2));

    await tester.tap(find.text('添加').first);
    expect(added, 'notify');
  });
}
