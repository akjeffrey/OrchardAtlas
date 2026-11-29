import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../domain/task_projects.dart';

bool publicMediaAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (address.isLoopback || address.isLinkLocal || address.isMulticast) {
    return false;
  }
  if (address.type == InternetAddressType.IPv4) {
    return !(b[0] == 0 ||
        b[0] == 10 ||
        b[0] == 127 ||
        b[0] >= 224 ||
        (b[0] == 169 && b[1] == 254) ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127));
  }
  // Reject mapped IPv4, unique-local, unspecified and non-global IPv6 ranges.
  return (b[0] & 0xe0) == 0x20;
}

List<TaskMediaCandidate> mediaCandidates(String html, Uri page) {
  final result = <TaskMediaCandidate>[];
  String decode(String value) => value
      .replaceAll('&amp;', '&')
      .replaceAll('&#38;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
  void add(String? value, TaskMediaKind kind) {
    if (value == null || result.length >= 12) {
      return;
    }
    final uri = page.resolve(decode(value.trim()));
    if (uri.scheme == 'https' &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        uri.toString().length <= 2000 &&
        !result.any((c) => c.url == uri)) {
      result.add(TaskMediaCandidate(uri, kind));
    }
  }

  for (final tag in RegExp(
    r'<(?:meta|img|video|source)\b[^>]*>',
    caseSensitive: false,
  ).allMatches(html)) {
    final attrs = <String, String>{};
    for (final a in RegExp(
      r'''([\w:-]+)\s*=\s*(["'])(.*?)\2''',
      dotAll: true,
    ).allMatches(tag.group(0)!)) {
      attrs[a.group(1)!.toLowerCase()] = a.group(3)!;
    }
    final type = (attrs['property'] ?? attrs['name'] ?? '').toLowerCase();
    if (type == 'og:image' ||
        type == 'og:image:secure_url' ||
        type == 'twitter:image') {
      add(attrs['content'], TaskMediaKind.image);
    }
    if (type == 'og:video' ||
        type == 'og:video:secure_url' ||
        type == 'og:video:url') {
      add(attrs['content'], TaskMediaKind.video);
    }
    if (tag.group(0)!.toLowerCase().startsWith('<img')) {
      add(attrs['src'] ?? attrs['data-src'], TaskMediaKind.image);
    }
    if (tag.group(0)!.toLowerCase().startsWith('<video')) {
      add(attrs['poster'], TaskMediaKind.image);
      add(attrs['src'], TaskMediaKind.video);
    }
    if (tag.group(0)!.toLowerCase().startsWith('<source') &&
        (attrs['type'] ?? '').startsWith('video/')) {
      add(attrs['src'], TaskMediaKind.video);
    }
  }
  return result;
}

class DeviceTaskMedia implements TaskMediaRepository {
  static const channel = MethodChannel('orchard_atlas/task_media');
  Future<(Uint8List, String, Uri)> _download(Uri initial, int limit) async {
    if (initial.scheme != 'https' ||
        initial.userInfo.isNotEmpty ||
        initial.host.isEmpty ||
        (initial.hasPort && initial.port != 443)) {
      throw const FormatException('Preview needs a public HTTPS link');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    client.findProxy = (_) => 'DIRECT';
    client.connectionFactory = (uri, proxyHost, proxyPort) async {
      final addresses = await InternetAddress.lookup(uri.host);
      if (addresses.isEmpty || addresses.any((a) => !publicMediaAddress(a))) {
        throw const FormatException(
          'Only public websites can provide previews',
        );
      }
      return Socket.startConnect(addresses.first, uri.port);
    };
    try {
      return await (() async {
        var uri = initial;
        for (var hop = 0; hop <= 3; hop++) {
          if (uri.scheme != 'https' ||
              uri.userInfo.isNotEmpty ||
              (uri.hasPort && uri.port != 443)) {
            throw const FormatException('Preview redirect is not public HTTPS');
          }
          final request = await client.getUrl(uri);
          request.followRedirects = false;
          request.headers.set(
            HttpHeaders.userAgentHeader,
            'OrchardAtlas task preview',
          );
          final response = await request.close();
          if ([301, 302, 303, 307, 308].contains(response.statusCode)) {
            final target = response.headers.value(HttpHeaders.locationHeader);
            if (target == null) {
              throw const FormatException('Invalid preview redirect');
            }
            uri = uri.resolve(target);
            continue;
          }
          if (response.statusCode != 200 || response.contentLength > limit) {
            throw StateError('Preview unavailable or too large');
          }
          final bytes = BytesBuilder(copy: false);
          await for (final chunk in response) {
            bytes.add(chunk);
            if (bytes.length > limit) {
              throw StateError('Preview is too large');
            }
          }
          return (
            bytes.takeBytes(),
            response.headers.contentType?.mimeType ?? '',
            uri,
          );
        }
        throw StateError('Too many preview redirects');
      })().timeout(const Duration(seconds: 25));
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<List<TaskMediaCandidate>> discover(Uri page) async {
    if (RegExp(
      r'\.(mp4|mov|m4v)(\?|$)',
      caseSensitive: false,
    ).hasMatch(page.toString())) {
      return [TaskMediaCandidate(page, TaskMediaKind.video)];
    }
    if (RegExp(
      r'\.(png|jpe?g|webp)(\?|$)',
      caseSensitive: false,
    ).hasMatch(page.toString())) {
      return [TaskMediaCandidate(page, TaskMediaKind.image)];
    }
    final data = await _download(page, 1024 * 1024);
    if (data.$2.startsWith('image/')) {
      return [TaskMediaCandidate(data.$3, TaskMediaKind.image)];
    }
    if (!data.$2.contains('html')) {
      throw StateError('This link does not expose a web preview');
    }
    return mediaCandidates(utf8.decode(data.$1, allowMalformed: true), data.$3);
  }

  @override
  Future<Uint8List> thumbnail(TaskMediaCandidate candidate) async {
    final data = await _download(
      candidate.url,
      candidate.kind == TaskMediaKind.video
          ? 12 * 1024 * 1024
          : 5 * 1024 * 1024,
    );
    if (!data.$2.startsWith(
      candidate.kind == TaskMediaKind.video ? 'video/' : 'image/',
    )) {
      throw StateError('This preview is not a supported image or video');
    }
    final bytes = await channel.invokeMethod<Uint8List>(
      candidate.kind == TaskMediaKind.video ? 'videoFrame' : 'image',
      data.$1,
    );
    if (bytes == null) {
      throw StateError('Could not create a task image');
    }
    return TaskAppearance(image: bytes).image!;
  }

  @override
  Future<void> open(Uri link) async {
    if (taskLinks(link.toString()).singleOrNull != link) {
      throw const FormatException('Invalid task link');
    }
    await channel.invokeMethod<void>('open', {'url': link.toString()});
  }
}
