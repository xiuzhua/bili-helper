// v1.5.1：自动重试只认 HTTP 5xx，不认 B站 自己的正数业务码
import 'package:bili_helper/api.dart';
import 'package:bili_helper/batch.dart';
import 'package:bili_helper/fastdl.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('B站 业务码（大于 500 的正数）不自动重试', () {
    expect(Batch.retryable(ApiError(87008, '充电专属视频，没充电下不了')), isFalse);
    expect(Batch.retryable(ApiError(62002, '稿件不可见')), isFalse);
    expect(Batch.retryable(ApiError(62004, '稿件审核中')), isFalse);
    expect(Batch.retryable(ApiError(10003, '不存在该稿件')), isFalse);
    expect(Batch.retryable(DlError(1000, 'x')), isFalse);
  });

  test('真正的服务器错误照样重试', () {
    expect(Batch.retryable(ApiError(500, '下载失败（HTTP 500）')), isTrue);
    expect(Batch.retryable(ApiError(503, '下载失败（HTTP 503）')), isTrue);
    expect(Batch.retryable(ApiError(599, 'x')), isTrue);
    expect(Batch.retryable(ApiError(429, 'x')), isTrue);
    expect(Batch.retryable(ApiError(-503, 'x')), isTrue);
    expect(Batch.retryable(DlError(502, 'x')), isTrue);
    expect(Batch.retryable(ApiError(-2, '合并失败')), isTrue);
    expect(Batch.retryable(ApiError(-352, '风控')), isTrue);
  });
}
