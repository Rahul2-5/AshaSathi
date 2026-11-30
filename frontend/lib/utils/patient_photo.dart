import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:frontend/config/app_config.dart';

/// Resolves a patient photo path into an [ImageProvider].
///
/// Handles the three shapes `photoPath` can take: a server upload path
/// (`uploads/...` in any form), an absolute local file path (POSIX or
/// Windows), or a full `http(s)` URL. Network images are disk-cached via
/// [CachedNetworkImageProvider] so photos survive offline sessions and never
/// re-download on rebuild.
///
/// [decodeWidth] (physical pixels) bounds the decoded bitmap so full-res
/// uploads don't blow up memory when shown as small avatars. Callers should
/// pass roughly `widget logical width * devicePixelRatio`.
ImageProvider? resolvePatientPhoto(
  String? photo, {
  Map<String, String>? headers,
  int? decodeWidth,
}) {
  final path = photo?.trim();
  if (path == null || path.isEmpty) return null;

  final normalized = path.replaceAll('\\', '/');
  final isWindowsAbsolutePath = RegExp(r'^[A-Za-z]:[/\\]').hasMatch(path);

  ImageProvider provider;
  if (normalized.contains('uploads/')) {
    final uploadIndex = normalized.indexOf('uploads/');
    provider = CachedNetworkImageProvider(
      '${AppConfig.apiBaseUrl}/${normalized.substring(uploadIndex)}',
      headers: headers,
    );
  } else if (path.startsWith('/') || isWindowsAbsolutePath) {
    // Local device path. Existence is not checked here (sync disk I/O must
    // not run during build) — callers handle failures via errorBuilder.
    provider = FileImage(File(path));
  } else if (path.startsWith('http://') || path.startsWith('https://')) {
    provider = CachedNetworkImageProvider(path, headers: headers);
  } else {
    provider = CachedNetworkImageProvider(
      '${AppConfig.apiBaseUrl}/$normalized',
      headers: headers,
    );
  }

  if (decodeWidth != null) {
    return ResizeImage(provider, width: decodeWidth, policy: ResizeImagePolicy.fit);
  }
  return provider;
}
