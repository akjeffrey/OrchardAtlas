import 'dart:typed_data' show BytesBuilder;
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../domain/cookbook.dart';

bool publicPhotoAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (b.length == 16) {
    return b.first & 0xe0 == 0x20 &&
        !(b[0] == 32 && b[1] == 1 && b[2] == 13 && b[3] == 184);
  }
  return ![0, 10, 127].contains(b[0]) &&
      b[0] < 224 &&
      !(b[0] == 169 && b[1] == 254 ||
          b[0] == 172 && b[1] >= 16 && b[1] <= 31 ||
          b[0] == 192 && [0, 168].contains(b[1]) ||
          b[0] == 100 && b[1] >= 64 && b[1] <= 127 ||
          b[0] == 198 && [18, 19].contains(b[1]));
}

Future<String> downloadRecipePhoto(String url) async {
  final client = HttpClient()
    ..findProxy = ((_) => 'DIRECT')
    ..connectionTimeout = const Duration(seconds: 8)
    ..connectionFactory = (uri, _, _) async {
      final addresses = await InternetAddress.lookup(uri.host);
      final task = await Socket.startConnect(
        addresses.firstWhere(publicPhotoAddress),
        443,
      );
      // Pin the vetted address but authenticate TLS against the original host.
      return ConnectionTask.fromSocket(
        task.socket.then(
          (socket) => SecureSocket.secure(socket, host: uri.host),
        ),
        task.cancel,
      );
    };
  Future<Uint8List> fetch() async {
    var uri = Uri.parse(url);
    const max = 8 * 1024 * 1024;
    for (var redirects = 0; redirects <= 3; redirects++) {
      if (!webLink(uri.toString()) ||
          uri.scheme != 'https' ||
          uri.port != 443) {
        throw const FormatException();
      }
      final request = await client.getUrl(uri);
      request.followRedirects = false;
      final response = await request.close();
      if (response.isRedirect) {
        uri = uri.resolve(response.headers.value('location')!);
        continue;
      }
      if (response.statusCode != 200 ||
          response.contentLength > max ||
          response.headers.contentType?.primaryType != 'image') {
        throw const FormatException();
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response) {
        if (bytes.length + chunk.length > max) throw const FormatException();
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }
    throw const FormatException();
  }

  try {
    final bytes = await fetch().timeout(const Duration(seconds: 20));
    final jpeg = await const MethodChannel('orchard_atlas/photos')
        .invokeMethod<Uint8List>('recipeJpeg', bytes);
    return base64Encode(jpeg!);
  } finally {
    client.close(force: true);
  }
}
