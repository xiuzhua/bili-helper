// 多连接分段下载 + 测速选 CDN + 断点续传。
// 思路移植自 link-downloader（https://github.com/MoyerZhang-Claude/link-downloader，GPL-3.0）app/fastdl.py：
// - 先用 Range: bytes=0-0 探测总大小、是否支持分段；不支持就退回单连接
// - 预分配文件，按连接数切段（每段至少 1MB）
// - 连接空下来时：先领没人管的段 → 再把「剩余时间最长」的段劈一半领后半（自然就会去帮拖后腿的连接）
// - 看门狗：某个连接连续 window 秒低于 150KB/s 就断开换地址，window 每次翻倍，最多 60 秒
// - 校验 Content-Range，起点对不上 / 不是 206 就当作不支持分段
// - 403 / 429 / 503 时少开一个连接
// - 每秒把各段进度写进 <文件>.part.json，App 被杀了下次还能接着下（不保存地址和 Cookie）
// - 请求头 Accept-Encoding: identity，免得 CDN 压缩后字节数对不上
//
// 这个文件只依赖 dio 和 dart:io，可以在电脑上直接跑测试（test/fastdl_test.dart）。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'dl_guard.dart';
import 'online.dart';

const kMinChunk = 1 << 20; // 每段至少 1MB
const kSlowBytesPerSec = 150 * 1024;

class DlError implements Exception {
  final int code; // HTTP 状态码，没有就是 -1
  final String message;

  /// 是网不通造成的（不是服务器说不行）
  final bool net;
  DlError(this.code, this.message, {this.net = false});

  factory DlError.of(String what, Object? e, [int code = -1]) => DlError(
    code,
    '$what：${isOffline(e)
        ? '网断了'
        : e is DioException
        ? (e.message ?? e.type.name)
        : e}',
    net: isOffline(e),
  );
  @override
  String toString() => message;
}

class RangeUnsupported implements Exception {
  final String why;
  RangeUnsupported(this.why);
  @override
  String toString() => '不支持分段下载：$why';
}

/// 把 [0, total) 切成最多 n 段，每段至少 minChunk。返回 [(起, 止)]，止是闭区间
List<(int, int)> planSegments(int total, int n, {int minChunk = kMinChunk}) {
  if (total <= 0) return const [];
  final maxN = max(1, total ~/ minChunk);
  final k = n.clamp(1, maxN);
  final size = total ~/ k;
  return [
    for (var i = 0; i < k; i++)
      (i * size, i == k - 1 ? total - 1 : (i + 1) * size - 1),
  ];
}

/// Content-Range: bytes 0-0/12345 → (起, 止, 总长)；总长未知是 -1
(int, int, int)? parseContentRange(String? h) {
  final m = RegExp(r'bytes\s+(\d+)-(\d+)/(\d+|\*)').firstMatch(h ?? '');
  if (m == null) return null;
  return (
    int.parse(m[1]!),
    int.parse(m[2]!),
    m[3] == '*' ? -1 : int.parse(m[3]!),
  );
}

/// 一段
class Seg {
  int start, end; // 闭区间；end 可能被劈开后变小
  int pos; // 下一个要请求的字节（已经发出去写的也算）
  int committed; // 真正写进文件的字节到哪儿了（存进度用这个）
  bool owned = false;
  double speed = 0; // 正在下这段的连接的速度（字节/秒）
  Seg(this.start, this.end, [int? at])
    : pos = at ?? start,
      committed = at ?? start;

  int get left => end - pos + 1;
  bool get done => pos > end;

  Map<String, int> toJson() => {'s': start, 'e': end, 'p': committed};
  factory Seg.fromJson(Map j) =>
      Seg(j['s'] as int, j['e'] as int, j['p'] as int);
}

/// 领一段活：没人管的段 → 把剩余时间最长的段劈一半 → 没有就返回 null
Seg? takeSeg(List<Seg> segs, {int minChunk = kMinChunk}) {
  for (final s in segs) {
    if (!s.done && !s.owned) return s;
  }
  Seg? best;
  var bestTime = -1.0;
  for (final s in segs) {
    if (!s.owned || s.left < 2 * minChunk) continue;
    final t = s.left / max(s.speed, 1.0);
    if (t > bestTime) {
      bestTime = t;
      best = s;
    }
  }
  if (best == null) return null;
  final mid = best.pos + best.left ~/ 2;
  final n = Seg(mid, best.end);
  best.end = mid - 1;
  segs.insert(segs.indexOf(best) + 1, n);
  return n;
}

class _Worker {
  final int id;
  int urlIdx = 0;
  Seg? seg;
  CancelToken? tok;
  bool aborted = false; // 被看门狗掐断的
  int bytes = 0, lastBytes = 0;
  double speed = 0;
  int slowSecs = 0;
  int window = 10;
  _Worker(this.id);
}

/// 测速：每个地址下前 [probeBytes] 字节，按速度从快到慢排，失败的放最后。
/// 结果按域名缓存 10 分钟，批量下载时不会每个视频都测一遍
class CdnRank {
  CdnRank._();
  static final CdnRank I = CdnRank._();
  final Map<String, (double, DateTime)> _cache = {};

  static String hostOf(String u) => Uri.tryParse(u)?.authority ?? u;

  Future<List<String>> sort(
    Dio dio,
    List<String> urls, {
    Map<String, dynamic> headers = const {},
    int probeBytes = 512 * 1024,
    Duration timeout = const Duration(seconds: 5),
    CancelToken? cancel,
  }) async {
    if (urls.length < 2) return urls;
    final now = DateTime.now();
    final need = <String>[];
    for (final u in urls) {
      final c = _cache[hostOf(u)];
      if (c == null || now.difference(c.$2).inMinutes >= 10) need.add(u);
    }
    if (need.isNotEmpty) {
      final speeds = await Future.wait(
        need.map((u) => _probe(dio, u, headers, probeBytes, timeout, cancel)),
      );
      for (var i = 0; i < need.length; i++) {
        _cache[hostOf(need[i])] = (speeds[i], DateTime.now());
      }
    }
    if (cancel?.isCancelled ?? false) return urls;
    final idx = {for (var i = 0; i < urls.length; i++) urls[i]: i};
    final out = List.of(urls)
      ..sort((a, b) {
        final sa = _cache[hostOf(a)]?.$1 ?? -1,
            sb = _cache[hostOf(b)]?.$1 ?? -1;
        if (sa != sb) return sb.compareTo(sa);
        return idx[a]!.compareTo(idx[b]!);
      });
    return out;
  }

  /// 测这个地址（字节/秒）；失败返回 -1
  static Future<double> _probe(
    Dio dio,
    String url,
    Map<String, dynamic> headers,
    int bytes,
    Duration timeout,
    CancelToken? cancel,
  ) async {
    final tok = CancelToken();
    final sub = cancel?.whenCancel.then((_) => tok.cancel());
    final sw = Stopwatch()..start();
    var got = 0;
    try {
      final r = await dio
          .get<ResponseBody>(
            url,
            cancelToken: tok,
            options: Options(
              responseType: ResponseType.stream,
              headers: {
                ...headers,
                'Range': 'bytes=0-${bytes - 1}',
                'Accept-Encoding': 'identity',
              },
              validateStatus: (_) => true,
              sendTimeout: timeout,
              receiveTimeout: timeout,
            ),
          )
          .timeout(timeout);
      final code = r.statusCode ?? 0;
      if (code != 200 && code != 206) return -1;
      await for (final c in r.data!.stream.timeout(timeout)) {
        got += c.length;
        if (got >= bytes || sw.elapsed > timeout) break;
      }
      if (got <= 0) return -1;
      return got / max(sw.elapsedMicroseconds / 1e6, 0.001);
    } catch (_) {
      return got > 0 ? got / max(sw.elapsedMicroseconds / 1e6, 0.001) : -1;
    } finally {
      try {
        tok.cancel();
      } catch (e) {
        DlGuard.warn('测速后断开连接', e);
      }
      sub?.ignore();
    }
  }
}

/// 下载一个文件到 [path]。[urls] 主地址在前、备用在后（建议先 CdnRank 排过）
class FastDownloader {
  final Dio dio;
  final List<String> urls;
  final String path;
  final int conns;
  final CancelToken? cancel;
  final void Function(int got, int total)? onProgress;
  final Map<String, dynamic> headers;
  final int minChunk;
  final int slowBytesPerSec;
  final int maxErrors;

  /// v1.4-B：开始写盘前调一次，参数是还要下多少字节；空间不够时在里面抛 [NoSpace]
  final Future<void> Function(int left)? beforeWrite;

  FastDownloader({
    required this.dio,
    required this.urls,
    required this.path,
    this.conns = 4,
    this.cancel,
    this.onProgress,
    this.headers = const {},
    this.minChunk = kMinChunk,
    this.slowBytesPerSec = kSlowBytesPerSec,
    int? maxErrors,
    this.beforeWrite,
  }) : maxErrors = maxErrors ?? 8 + conns * 2;

  String get statePath => '$path.part.json';

  late List<Seg> _segs;
  int _total = 0;
  int _got = 0;
  int _errors = 0;
  int _live = 0; // 还在干活的连接数
  Object? _fatal;
  bool _stop = false;
  final List<_Worker> _workers = [];

  /// 实际用了几个连接（测试 / 日志用）
  int get usedConns => _workers.length;
  bool resumed = false;
  bool ranged = true;

  bool get _userCancelled => cancel?.isCancelled ?? false;

  Never _throwCancel() => throw DioException(
    requestOptions: RequestOptions(path: path),
    type: DioExceptionType.cancel,
  );

  Future<void> run() async {
    if (urls.isEmpty) throw DlError(-1, '没有可用的下载地址');
    final (total, ok, at) = await _probe();
    if (_userCancelled) _throwCancel();
    if (!ok || total <= 0) {
      ranged = false;
      if (total > 0) await beforeWrite?.call(total);
      await _single();
      return;
    }
    _total = total;
    await beforeWrite?.call(_total - await _haveBytes());
    await _prepare();
    final cancelSub = cancel?.whenCancel.then((_) {
      _stop = true;
      for (final w in _workers) {
        w.tok?.cancel();
      }
    });
    final n = max(1, min(conns, _total ~/ minChunk)); // 小文件不开那么多连接
    final timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    try {
      final futures = <Future<void>>[];
      for (var i = 0; i < n; i++) {
        final w = _Worker(i)..urlIdx = at;
        _workers.add(w);
        _live++;
        futures.add(_work(w));
      }
      await Future.wait(futures);
    } finally {
      timer.cancel();
      cancelSub?.ignore();
    }
    if (_userCancelled) {
      await _saveState();
      _throwCancel();
    }
    if (_segs.every((s) => s.done && s.committed > s.end)) {
      // v1.3：参考 link-downloader v2.5.6 的教训：分段都「完成」了也要核对文件大小，
      // 服务器回错段时可能大小对不上；对不上就删掉重下，不交出一个坏文件
      final len = await File(path).length();
      if (len != _total) {
        try {
          await File(path).delete();
          await File(statePath).delete();
        } catch (e) {
          DlGuard.warn('删掉大小不对的文件', e);
        }
        throw DlError(-1, '文件大小对不上（$len / $_total），已删掉重下');
      }
      onProgress?.call(_total, _total);
      await _saveChain; // 等排队中的进度写完再删，免得删完又被写出来
      try {
        await File(statePath).delete();
      } catch (e) {
        DlGuard.warn('删进度文件', e);
      }
      return;
    }
    await _saveState();
    final f = _fatal;
    if (f is RangeUnsupported && _got == 0) {
      // 一个字节都没下成就发现不支持分段：退回单连接
      ranged = false;
      await _single();
      return;
    }
    if (f != null) throw f;
    throw DlError(-1, '下载没完成');
  }

  /// 探测：(总大小, 支持分段, 能用的地址下标)
  Future<(int, bool, int)> _probe() async {
    Object? last;
    for (var i = 0; i < urls.length; i++) {
      if (_userCancelled) _throwCancel();
      final tok = CancelToken();
      final sub = cancel?.whenCancel.then((_) => tok.cancel());
      try {
        final r = await dio.get<ResponseBody>(
          urls[i],
          cancelToken: tok,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              ...headers,
              'Range': 'bytes=0-0',
              'Accept-Encoding': 'identity',
            },
            validateStatus: (_) => true,
            receiveTimeout: const Duration(seconds: 20),
          ),
        );
        final code = r.statusCode ?? 0;
        if (code == 206) {
          final cr = parseContentRange(r.headers.value('content-range'));
          await _drain(r, tok);
          if (cr != null && cr.$1 == 0 && cr.$3 > 0) return (cr.$3, true, i);
          return (-1, false, i);
        }
        await _drain(r, tok);
        if (code == 200) {
          final len =
              int.tryParse(r.headers.value('content-length') ?? '') ?? -1;
          return (len, false, i);
        }
        last = DlError(code, '下载失败（HTTP $code）');
      } on DioException catch (e) {
        if (_userCancelled) _throwCancel();
        last = e;
      } finally {
        sub?.ignore();
      }
    }
    if (last is DlError) throw last;
    throw DlError.of('连不上下载地址', last);
  }

  static Future<void> _drain(Response<ResponseBody> r, CancelToken tok) async {
    try {
      tok.cancel();
    } catch (e) {
      DlGuard.warn('断开探测连接', e);
    }
    try {
      await r.data?.stream.listen((_) {}).cancel();
    } catch (e) {
      DlGuard.warn('丢弃探测响应', e);
    }
  }

  /// 读上次的进度；对不上就重新开始
  /// 上次已经下好的字节数（只粗看进度文件，查空间用；拿不准就当 0）
  Future<int> _haveBytes() async {
    try {
      final st = File(statePath);
      if (!await st.exists() || !await File(path).exists()) return 0;
      final j = jsonDecode(await st.readAsString()) as Map;
      if (j['total'] != _total) return 0;
      var n = 0;
      for (final e in (j['segs'] as List)) {
        final g = Seg.fromJson(e as Map);
        n += max(0, g.committed - g.start);
      }
      return n.clamp(0, _total);
    } catch (e) {
      DlGuard.warn('读下载进度', e);
      return 0;
    }
  }

  Future<void> _prepare() async {
    final f = File(path);
    final st = File(statePath);
    List<Seg>? segs;
    try {
      if (await st.exists() && await f.exists() && await f.length() == _total) {
        final j = jsonDecode(await st.readAsString()) as Map;
        if (j['total'] == _total) {
          segs = [for (final e in (j['segs'] as List)) Seg.fromJson(e as Map)];
          // 段要正好铺满 [0, total)
          var at = 0;
          for (final s in segs) {
            if (s.start != at ||
                s.end < s.start ||
                s.committed < s.start ||
                s.committed > s.end + 1) {
              segs = null;
              break;
            }
            at = s.end + 1;
          }
          if (segs != null && at != _total) segs = null;
        }
      }
    } catch (_) {
      segs = null;
    }
    if (segs != null) {
      resumed = true;
      _segs = segs;
    } else {
      _segs = [
        for (final (a, b) in planSegments(_total, conns, minChunk: minChunk))
          Seg(a, b),
      ];
      await f.parent.create(recursive: true);
      final raf = await f.open(mode: FileMode.write);
      try {
        await raf.truncate(_total); // 预分配
      } on FileSystemException catch (e) {
        if (DlGuard.isNoSpace(e)) {
          throw NoSpace('存储空间不够：这个文件要 ${DlGuard.mb(_total)}，放不下。清理一下空间再点「重试」');
        }
        rethrow;
      } finally {
        await raf.close();
      }
    }
    _got = _segs.fold(0, (a, s) => a + (s.committed - s.start));
    onProgress?.call(_got, _total);
    await _saveState();
  }

  Future<void> _saveChain = Future.value();

  /// 进度写盘排队进行（每秒一次 + 结束时一次），不会两次写同一个文件打架
  Future<void> _saveState() {
    final snap = jsonEncode({
      'total': _total,
      'segs': [for (final s in _segs) s.toJson()],
    });
    return _saveChain = _saveChain.then((_) async {
      try {
        await File(statePath).writeAsString(snap, flush: true);
      } catch (e) {
        DlGuard.warn('存下载进度', e);
      }
    });
  }

  void _tick() {
    var sum = 0.0;
    for (final w in _workers) {
      final d = w.bytes - w.lastBytes;
      w.lastBytes = w.bytes;
      w.speed = w.speed == 0 ? d.toDouble() : w.speed * 0.6 + d * 0.4;
      sum += w.speed;
      final s = w.seg;
      if (s == null) {
        w.slowSecs = 0;
        continue;
      }
      s.speed = w.speed;
      // 看门狗：连续 window 秒都很慢 → 断开这条连接，换个地址重连
      if (d < slowBytesPerSec) {
        if (++w.slowSecs >= w.window) {
          w.aborted = true;
          w.tok?.cancel();
          w.slowSecs = 0;
          w.window = min(w.window * 2, 60);
        }
      } else {
        w.slowSecs = 0;
      }
    }
    speed = sum;
    _saveState();
  }

  /// 当前总速度（字节/秒）
  double speed = 0;

  Future<void> _work(_Worker w) async {
    try {
      while (!_stop) {
        final s = takeSeg(_segs, minChunk: minChunk);
        if (s == null) {
          if (_segs.every((x) => x.done)) break;
          await Future.delayed(
            const Duration(milliseconds: 300),
          ); // 别人手里还有活，等等看会不会放出来
          continue;
        }
        s.owned = true;
        s.speed = w.speed;
        w.seg = s;
        try {
          await _fetchSeg(w, s);
          _errors = max(0, _errors - 1);
        } catch (e) {
          if (_userCancelled || _stop) break;
          if (DlGuard.isNoSpace(e)) {
            // 磁盘满了：所有连接都停，不再换地址硬试
            _fatal = DlGuard.noSpaceMidway();
            _stop = true;
            break;
          }
          if (w.aborted) {
            w.aborted = false;
            w.urlIdx++; // 太慢：换个地址
            continue;
          }
          if (e is RangeUnsupported) {
            w.urlIdx++;
            _errors++;
            if ((_got == 0 && _errors >= urls.length) || _errors >= maxErrors) {
              _fatal = e;
              _stop = true;
              break;
            }
            continue;
          }
          final code = e is DlError
              ? e.code
              : (e is DioException ? (e.response?.statusCode ?? -1) : -1);
          _errors++;
          w.urlIdx++;
          if (_errors >= maxErrors) {
            _fatal = e is DlError ? e : DlError.of('下载出错', e, code);
            _stop = true;
            break;
          }
          if ((code == 403 || code == 429 || code == 503) && _live > 1) {
            break; // 服务器嫌连接太多：这条连接退出，剩下的接着干
          }
          await Future.delayed(Duration(milliseconds: 500 * min(_errors, 6)));
        } finally {
          s.owned = false;
          s.speed = 0;
          w.seg = null;
          w.tok = null;
        }
      }
    } finally {
      _live--;
    }
  }

  Future<void> _fetchSeg(_Worker w, Seg s) async {
    final url = urls[w.urlIdx % urls.length];
    final tok = CancelToken();
    w.tok = tok;
    if (_stop) tok.cancel();
    final r = await dio.get<ResponseBody>(
      url,
      cancelToken: tok,
      options: Options(
        responseType: ResponseType.stream,
        headers: {
          ...headers,
          'Range': 'bytes=${s.pos}-${s.end}',
          'Accept-Encoding': 'identity',
        },
        validateStatus: (_) => true,
        receiveTimeout: const Duration(seconds: 30),
      ),
    );
    final code = r.statusCode ?? 0;
    if (code >= 400) {
      await _drain(r, tok);
      throw DlError(code, '下载失败（HTTP $code）');
    }
    if (code != 206) {
      await _drain(r, tok);
      throw RangeUnsupported('HTTP $code');
    }
    final cr = parseContentRange(r.headers.value('content-range'));
    if (cr == null || cr.$1 != s.pos || (cr.$3 > 0 && cr.$3 != _total)) {
      await _drain(r, tok);
      throw RangeUnsupported(
        'Content-Range 对不上：${r.headers.value('content-range')}',
      );
    }
    final raf = await File(
      path,
    ).open(mode: FileMode.append); // append 模式不截断，可以随意 setPosition
    try {
      await raf.setPosition(s.pos);
      await for (final chunk in r.data!.stream) {
        final room = s.end - s.pos + 1; // 段可能刚被别的连接劈走一半
        if (room <= 0) break;
        final data = chunk.length > room
            ? Uint8List.sublistView(chunk, 0, room)
            : chunk;
        final at = s.pos;
        s.pos += data.length; // 先占位，免得写的时候被劈到中间
        try {
          await raf.writeFrom(data);
        } catch (_) {
          s.pos = at;
          rethrow;
        }
        s.committed = s.pos;
        _got += data.length;
        w.bytes += data.length;
        onProgress?.call(_got, _total);
        if (s.pos > s.end || _stop) break;
      }
    } finally {
      await raf.close();
      try {
        tok.cancel();
      } catch (e) {
        DlGuard.warn('断开分段连接', e);
      }
    }
    if (_stop && !s.done) throw DlError(-1, '已停止');
    if (!s.done) throw DlError(-1, '连接提前断了', net: true);
  }

  /// 不支持分段：普通单连接下载，地址挨个试
  Future<void> _single() async {
    Object? last;
    try {
      await File(statePath).delete();
    } catch (e) {
      DlGuard.warn('删进度文件', e);
    }
    for (final u in urls) {
      try {
        final r = await dio.download(
          u,
          path,
          cancelToken: cancel,
          onReceiveProgress: onProgress,
          options: Options(
            headers: {...headers, 'Accept-Encoding': 'identity'},
            receiveTimeout: const Duration(seconds: 60),
            validateStatus: (_) => true,
          ),
        );
        final code = r.statusCode ?? 0;
        if (code >= 400) throw DlError(code, '下载失败（HTTP $code）');
        return;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel || _userCancelled) rethrow;
        if (DlGuard.isNoSpace(e)) throw DlGuard.noSpaceMidway();
        last = e;
      } on DlError catch (e) {
        last = e;
      }
    }
    if (last is DioException) throw DlError.of('下载出错', last);
    throw last ?? DlError(-1, '没有可用的下载地址');
  }
}

/// 删掉某个下载的半成品和进度文件
Future<void> removePartial(String path) async {
  for (final p in [path, '$path.part.json']) {
    try {
      final f = File(p);
      if (await f.exists()) await f.delete();
    } catch (e) {
      DlGuard.warn('删半成品', e);
    }
  }
}
