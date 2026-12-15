import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tieba_frosted/core/device.dart';
import 'package:tieba_frosted/data/api.dart';
import 'package:tieba_frosted/data/models.dart';

/// 官方 `/c/c/img/portrait` 成功后返回新头像路径（TiebaLite 只读 error_msg，
/// 这里多认一个 `data.portrait`，拿得到就不用再拉一次资料）。
const _okBody = '{"error_code":"0","error_msg":"","data":{"portrait":"tb.1.9b2c"}}';

class _PortraitAdapter implements HttpClientAdapter {
  _PortraitAdapter(this.body);

  final String body;

  String captured = '';
  String path = '';
  String cookie = '';

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    path = options.path;
    cookie = '${options.headers['cookie'] ?? ''}';
    final bytes = <int>[];
    if (requestStream != null) {
      await for (final chunk in requestStream) {
        bytes.addAll(chunk);
      }
    }
    captured = utf8.decode(bytes, allowMalformed: true);
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

TiebaApi _api(_PortraitAdapter adapter, {String bduss = 'BDUSS_TEST'}) => TiebaApi(
  device: TiebaDevice.ephemeral(),
  dio: Dio()..httpClientAdapter = adapter,
  credentialProvider: () => (
    bduss: bduss,
    stoken: 'ST',
    tbs: '',
    uid: '1001',
    zid: '',
    webCookie: '',
  ),
);

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('tf_portrait_'));
  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  File imageFile() {
    final file = File('${tmp.path}/portrait.png');
    file.writeAsBytesSync(List<int>.filled(128, 9));
    return file;
  }

  test('上传头像走 multipart 的 pic 字段，路径是 /c/c/img/portrait', () async {
    final adapter = _PortraitAdapter(_okBody);
    final portrait = await _api(adapter).uploadPortrait(file: imageFile());

    expect(portrait, 'tb.1.9b2c');
    expect(adapter.path, endsWith('/c/c/img/portrait'));
    // 与 TiebaLite `MyMultipartBody` 一致：字段名 pic、文件名 file，
    // 只带一个 _client_version，不参与排序签名。
    expect(adapter.captured, contains('name="pic"; filename="file"'));
    expect(adapter.captured, contains('name="_client_version"'));
    expect(adapter.captured, isNot(contains('name="sign"')));
    // 身份靠 Cookie：只有 ka=open 会变成「未登录」。
    expect(adapter.cookie, contains('BDUSS=BDUSS_TEST'));
    expect(adapter.cookie, contains('ka=open'));
  });

  test('服务端没回头像路径时返回空串，交给调用方重新拉资料', () async {
    final adapter = _PortraitAdapter('{"error_code":"0","error_msg":""}');
    expect(await _api(adapter).uploadPortrait(file: imageFile()), isEmpty);
  });

  test('服务端报错时抛出带文案的异常', () async {
    final adapter = _PortraitAdapter(
      '{"error_code":"340006","error_msg":"图片格式不正确"}',
    );
    await expectLater(
      _api(adapter).uploadPortrait(file: imageFile()),
      throwsA(
        isA<TiebaApiException>().having((e) => e.message, 'message', '图片格式不正确'),
      ),
    );
  });

  test('空文件直接失败，不发请求', () async {
    final adapter = _PortraitAdapter(_okBody);
    final empty = File('${tmp.path}/empty.png')..writeAsBytesSync(const []);
    await expectLater(
      _api(adapter).uploadPortrait(file: empty),
      throwsA(isA<TiebaApiException>()),
    );
    expect(adapter.path, isEmpty);
  });
}
