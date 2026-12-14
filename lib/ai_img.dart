// v1.3：发给 AI 的图片。选好后缩到长边 1568 像素、转 JPEG（省流量、省 token），存在 App 自己的目录里。
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

class AiImages {
  AiImages._();

  /// 输入框上方等着发出去的图片
  static final pending = ValueNotifier<List<String>>(const []);
  static const max = 4;

  /// 长边超过 [side] 就缩小，统一转成 JPEG；认不出来返回 null
  static Uint8List? shrink(Uint8List bytes, {int side = 1568}) {
    final im = img.decodeImage(bytes);
    if (im == null) return null;
    var o = im;
    final long = im.width > im.height ? im.width : im.height;
    if (long > side) {
      o = im.width >= im.height
          ? img.copyResize(
              im,
              width: side,
              interpolation: img.Interpolation.average,
            )
          : img.copyResize(
              im,
              height: side,
              interpolation: img.Interpolation.average,
            );
    }
    return Uint8List.fromList(img.encodeJpg(o, quality: 85));
  }

  /// 选图（可多选）→ 处理好放进 [pending]；返回出错说明，null = 好了
  static Future<String?> pick() async {
    final left = max - pending.value.length;
    if (left <= 0) return '一次最多带 $max 张图';
    final files = await FilePicker.pickFiles(
      type: FileType.image,
      dialogTitle: '选要发给 AI 的图片',
    );
    if (files.isEmpty) return null;
    final dir = Directory(
      '${(await getApplicationSupportDirectory()).path}/ai_img',
    );
    await dir.create(recursive: true);
    final add = <String>[];
    var bad = 0;
    for (final f in files.take(left)) {
      Uint8List? out;
      try {
        out = await compute(shrink, await f.xFile.readAsBytes());
      } catch (_) {}
      if (out == null) {
        bad++;
        continue;
      }
      final p =
          '${dir.path}/${DateTime.now().microsecondsSinceEpoch}_${add.length}.jpg';
      await File(p).writeAsBytes(out);
      add.add(p);
    }
    pending.value = [...pending.value, ...add];
    if (bad > 0) return '有 $bad 张图读不出来，跳过了';
    if (files.length > left) return '一次最多带 $max 张，多的没加';
    return null;
  }

  static void drop(String p) {
    pending.value = [...pending.value]..remove(p);
    _del(p);
  }

  static void _del(String p) {
    try {
      File(p).deleteSync();
    } catch (_) {}
  }

  /// 删对话时把它的图片也删掉
  static void deleteAll(Iterable<String> paths) => paths.forEach(_del);
}
