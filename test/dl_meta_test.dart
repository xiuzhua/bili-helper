import 'package:bili_helper/dl_meta.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('章节：只要 type 2，排序、去重叠、补到结尾', () {
    final c = parseViewPoints([
      {'type': 2, 'from': 60, 'to': 130, 'content': '第二段'},
      {'type': 2, 'from': 0, 'to': 70, 'content': '开头'},
      {'type': 1, 'from': 10, 'to': 20, 'content': '高能进度条'},
      {'type': 2, 'from': 50, 'to': 40, 'content': '坏的'},
      {'type': 2, 'from': 200, 'to': 300, 'content': ''},
    ], duration: 150);
    expect(c.map((e) => e.title), ['开头', '第二段']);
    expect(c[0].to, 60);
    expect(c[1].to, 150);
  });

  test('ffmetadata 转义和章节', () {
    final m = ffMetadata(
      title: 'a=b;c#d',
      artist: 'UP',
      chapters: const [Chapter(0, 12.5, '开场'), Chapter(12.5, 60, '正片')],
    );
    expect(m.startsWith(';FFMETADATA1\n'), isTrue);
    expect(m, contains(r'title=a\=b\;c\#d'));
    expect(m, contains('START=12500'));
    expect(m, contains('END=60000'));
    expect('[CHAPTER]'.allMatches(m).length, 2);
  });

  test('NFO', () {
    final x = buildNfo(
      NfoInfo(
        title: '标题 <1> & 2',
        bvid: 'BV1xx411c7mD',
        page: 2,
        plot: '简介第一行\n第二行',
        upName: '某UP',
        upMid: 42,
        genre: '知识',
        tags: const ['a', 'b'],
        pub: DateTime(2024, 3, 5),
        durationSec: 61,
      ),
      added: DateTime(2026, 12, 12),
    );
    expect(x, contains('<title>标题 &lt;1&gt; &amp; 2</title>'));
    expect(x, contains('<runtime>2</runtime>'));
    expect(x, contains('<premiered>2024-03-05</premiered>'));
    expect(x, contains('<year>2024</year>'));
    expect(
      x,
      contains(
        '<uniqueid type="bilibili" default="true">BV1xx411c7mD</uniqueid>',
      ),
    );
    expect(x, contains('https://www.bilibili.com/video/BV1xx411c7mD?p=2'));
    expect(x, contains('<tag>b</tag>'));
    expect(x, contains('<genre>知识</genre>'));
    expect(x.trim().endsWith('</movie>'), isTrue);
  });

  test('封装参数：MP4 + 封面 + 章节 + FLAC', () {
    final a = muxArgs(
      const MuxPlan(
        video: 'v.m4s',
        out: 'o.mp4',
        audios: [MuxAudio('a.m4s')],
        flac: true,
        meta: 'm.txt',
        cover: 'c.jpg',
        subs: [MuxSub('s.srt')], // MP4 不放字幕
      ),
    );
    expect(a.join(' '), startsWith('-y -i v.m4s -i a.m4s -i m.txt -i c.jpg'));
    expect(a, isNot(contains('s.srt')));
    expect(a.join(' '), contains('-map 3:v:0'));
    expect(a.join(' '), contains('-map_metadata 2 -map_chapters 2'));
    expect(a.join(' '), contains('-strict -2'));
    expect(a.join(' '), contains('-disposition:v:1 attached_pic'));
    expect(a.join(' '), contains('-movflags +faststart'));
    expect(a.last, 'o.mp4');
  });

  test('封装参数：MKV + 字幕 + 附件封面', () {
    final a = muxArgs(
      const MuxPlan(
        video: 'v.m4s',
        out: 'o.mkv',
        mkv: true,
        flac: true,
        audios: [MuxAudio('a.m4s')],
        cover: 'c.png',
        subs: [
          MuxSub('zh.srt', lang: 'chi', title: '中文', isDefault: true),
          MuxSub('dm.ass'),
        ],
      ),
    ).join(' ');
    expect(a, contains('-map 2:s:0 -map 3:s:0'));
    expect(a, contains('-metadata:s:s:0 language=chi'));
    expect(a, contains('-disposition:s:0 default'));
    expect(a, contains('-attach c.png -metadata:s:t mimetype=image/png'));
    expect(a, contains('filename=cover.png'));
    expect(a, isNot(contains('-strict')));
    expect(a, isNot(contains('faststart')));
    expect(a, isNot(contains('attached_pic')));
  });

  test('plain() 去掉附加内容', () {
    const p = MuxPlan(
      video: 'v',
      out: 'o',
      meta: 'm',
      cover: 'c',
      subs: [MuxSub('s')],
    );
    expect(p.hasExtras, isTrue);
    expect(p.plain().hasExtras, isFalse);
    expect(isoLang('ai-zh'), 'chi');
    expect(isoLang('en-US'), 'eng');
    expect(isoLang('xx'), 'und');
  });
}
