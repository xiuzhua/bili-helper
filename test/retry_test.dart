import 'dart:async';
import 'dart:io';

import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/fastdl.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('重试间隔越来越长，最多 15 分钟，风控翻倍', () {
    expect(Batch.retryDelay(1).inSeconds, 10);
    expect(Batch.retryDelay(2).inSeconds, 30);
    expect(Batch.retryDelay(3).inSeconds, 90);
    expect(Batch.retryDelay(1, risk: true).inSeconds, 20);
    expect(Batch.retryDelay(9).inSeconds, 900);
  });

  test('哪些错误值得重试', () {
    final opts = RequestOptions(path: '/');
    expect(
      Batch.retryable(
        DioException(
          requestOptions: opts,
          type: DioExceptionType.connectionTimeout,
        ),
      ),
      isTrue,
    );
    expect(
      Batch.retryable(
        DioException(requestOptions: opts, type: DioExceptionType.cancel),
      ),
      isFalse,
    );
    expect(Batch.retryable(DlError(503, 'x')), isTrue);
    expect(Batch.retryable(DlError(-1, '断了')), isTrue);
    expect(Batch.retryable(DlError(404, 'x')), isFalse);
    expect(Batch.retryable(DlError(-1, '已停止')), isFalse);
    expect(Batch.retryable(ApiError(-412, '风控')), isTrue);
    expect(Batch.retryable(ApiError(-404, '视频不见了')), isFalse);
    expect(Batch.retryable(ApiError(-1, 'FFmpeg 处理失败')), isFalse);
    expect(Batch.retryable(ApiError(-1, '下载出错：x')), isTrue);
    expect(Batch.retryable(const SocketException('x')), isTrue);
    expect(Batch.retryable(TimeoutException('x')), isTrue);
    expect(Batch.retryable(StateError('x')), isFalse);
  });
}
