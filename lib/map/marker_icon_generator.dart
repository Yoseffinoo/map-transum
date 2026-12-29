import 'dart:typed_data';
import 'dart:ui' as ui;

import 'map_geojson_builder.dart'
    show
        busIconImageId,
        normalizeIconKey,
        railCapsuleImageId,
        railIconImageId,
        resolveValidHexString;

export 'map_geojson_builder.dart'
    show
        busIconImageId,
        normalizeIconKey,
        railCapsuleImageId,
        railIconImageId;

// Cache sprite PNG in-memory agar warna koridor yang sama tidak dirender ulang.
final Map<String, Uint8List> _spriteCache = <String, Uint8List>{};

const ui.Color _white = ui.Color(0xFFFFFFFF);

/// Menghapus seluruh cache sprite PNG (dipakai bila sistem meminta pengosongan memori).
void clearMarkerSpriteCache() {
  _spriteCache.clear();
}

/// Menghitung himpunan ID sprite yang dibutuhkan untuk daftar warna koridor tertentu.
Set<String> markerSpriteIdsForColors(Iterable<String> hexColors) {
  final ids = <String>{};
  for (final raw in hexColors) {
    final normalized = normalizeIconKey(raw);
    ids.add(railCapsuleImageId(normalized));
    ids.add(busIconImageId(normalized));
    ids.add(railIconImageId(normalized));
  }
  return ids;
}

/// Merender seluruh sprite PNG in-memory (kapsul rel, ikon bus, ikon kereta)
/// untuk setiap warna koridor unik yang belum ada di cache.
Future<Map<String, Uint8List>> generateMarkerSprites(
  Iterable<String> hexColors,
) async {
  final output = <String, Uint8List>{};
  final uniqueNormalized = <String>{};

  for (final raw in hexColors) {
    uniqueNormalized.add(normalizeIconKey(raw));
  }

  for (final key in uniqueNormalized) {
    final color = _colorFromNormalizedHex(key);

    final capsuleId = railCapsuleImageId(key);
    final cachedCapsule = _spriteCache[capsuleId];
    if (cachedCapsule != null) {
      output[capsuleId] = cachedCapsule;
    } else {
      final rendered = await _renderRailCapsulePng(color);
      _spriteCache[capsuleId] = rendered;
      output[capsuleId] = rendered;
    }

    final busId = busIconImageId(key);
    final cachedBus = _spriteCache[busId];
    if (cachedBus != null) {
      output[busId] = cachedBus;
    } else {
      final rendered = await _renderBusIconPng(color);
      _spriteCache[busId] = rendered;
      output[busId] = rendered;
    }

    final railId = railIconImageId(key);
    final cachedRail = _spriteCache[railId];
    if (cachedRail != null) {
      output[railId] = cachedRail;
    } else {
      final rendered = await _renderRailIconPng(color);
      _spriteCache[railId] = rendered;
      output[railId] = rendered;
    }
  }

  return output;
}

ui.Color _colorFromNormalizedHex(String normalizedHex) {
  final safeHex = resolveValidHexString('#$normalizedHex', '#00529B');
  final parsed = int.tryParse('FF${safeHex.substring(1)}', radix: 16);
  return ui.Color(parsed ?? 0xFF00529B);
}

Future<Uint8List> _finishPictureToPng(
  ui.PictureRecorder recorder,
  int width,
  int height,
) async {
  final picture = recorder.endRecording();
  ui.Image? image;
  try {
    image = await picture.toImage(width, height);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null) {
      throw StateError('Gagal mengonversi sprite marker menjadi PNG.');
    }
    return byteData.buffer.asUint8List();
  } finally {
    image?.dispose();
    picture.dispose();
  }
}

/// Sprite kapsul memanjang vertikal 14x34 px untuk kereta saat zoom out (< 13).
Future<Uint8List> _renderRailCapsulePng(ui.Color corridorColor) async {
  const width = 14;
  const height = 34;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    const ui.Rect.fromLTWH(0, 0, 14, 34),
  );

  final pill = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(1.5, 1.5, 11.0, 31.0),
    const ui.Radius.circular(5.5),
  );

  final fillPaint = ui.Paint()
    ..color = corridorColor
    ..style = ui.PaintingStyle.fill
    ..isAntiAlias = true;
  final strokePaint = ui.Paint()
    ..color = _white
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.0
    ..isAntiAlias = true;

  canvas.drawRRect(pill, fillPaint);
  canvas.drawRRect(pill, strokePaint);

  return _finishPictureToPng(recorder, width, height);
}

/// Sprite ikon vektor depan bus 44x44 px (scale 2x) untuk zoom in (>= 13).
Future<Uint8List> _renderBusIconPng(ui.Color corridorColor) async {
  const size = 44;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    const ui.Rect.fromLTWH(0, 0, 44, 44),
  );

  final bgFill = ui.Paint()
    ..color = corridorColor
    ..style = ui.PaintingStyle.fill
    ..isAntiAlias = true;
  final whiteFill = ui.Paint()
    ..color = _white
    ..style = ui.PaintingStyle.fill
    ..isAntiAlias = true;
  final whiteStroke = ui.Paint()
    ..color = _white
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.8
    ..isAntiAlias = true;

  // Badge lingkaran koridor dengan pinggiran putih tipis.
  canvas.drawCircle(const ui.Offset(22, 22), 18.8, bgFill);
  canvas.drawCircle(const ui.Offset(22, 22), 18.8, whiteStroke);

  // Badan utama bus.
  final body = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(12.5, 10.5, 19.0, 19.0),
    const ui.Radius.circular(3.5),
  );
  canvas.drawRRect(body, whiteFill);

  // Roda kiri dan kanan di bawah badan bus.
  final leftWheel = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(14.5, 28.5, 3.8, 4.6),
    const ui.Radius.circular(1.2),
  );
  final rightWheel = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(25.7, 28.5, 3.8, 4.6),
    const ui.Radius.circular(1.2),
  );
  canvas.drawRRect(leftWheel, whiteFill);
  canvas.drawRRect(rightWheel, whiteFill);

  // Strip papan tujuan kecil dan kaca depan bus berwarna koridor.
  final routeBar = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(17.5, 12.2, 9.0, 1.8),
    const ui.Radius.circular(0.9),
  );
  final windshield = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(14.8, 15.2, 14.4, 7.2),
    const ui.Radius.circular(1.6),
  );
  canvas.drawRRect(routeBar, bgFill);
  canvas.drawRRect(windshield, bgFill);

  // Dua lampu depan bus.
  canvas.drawCircle(const ui.Offset(16.6, 25.8), 1.7, bgFill);
  canvas.drawCircle(const ui.Offset(27.4, 25.8), 1.7, bgFill);

  return _finishPictureToPng(recorder, size, size);
}

/// Sprite ikon vektor depan kereta 44x44 px (scale 2x) untuk zoom in (>= 13).
Future<Uint8List> _renderRailIconPng(ui.Color corridorColor) async {
  const size = 44;
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(
    recorder,
    const ui.Rect.fromLTWH(0, 0, 44, 44),
  );

  final bgFill = ui.Paint()
    ..color = corridorColor
    ..style = ui.PaintingStyle.fill
    ..isAntiAlias = true;
  final whiteFill = ui.Paint()
    ..color = _white
    ..style = ui.PaintingStyle.fill
    ..isAntiAlias = true;
  final whiteStroke = ui.Paint()
    ..color = _white
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.8
    ..isAntiAlias = true;
  final railStroke = ui.Paint()
    ..color = _white
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = 2.1
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round
    ..isAntiAlias = true;

  // Badge lingkaran koridor dengan pinggiran putih tipis.
  canvas.drawCircle(const ui.Offset(22, 22), 18.8, bgFill);
  canvas.drawCircle(const ui.Offset(22, 22), 18.8, whiteStroke);

  // Moncong dan badan depan kereta.
  final body = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(13.8, 9.5, 16.4, 18.2),
    const ui.Radius.circular(4.8),
  );
  canvas.drawRRect(body, whiteFill);

  // Kaca depan lebar kereta.
  final windshield = ui.RRect.fromRectAndRadius(
    const ui.Rect.fromLTWH(16.0, 12.8, 12.0, 7.2),
    const ui.Radius.circular(1.8),
  );
  canvas.drawRRect(windshield, bgFill);

  // Lampu depan kembar kereta.
  canvas.drawCircle(const ui.Offset(17.8, 23.8), 1.6, bgFill);
  canvas.drawCircle(const ui.Offset(26.2, 23.8), 1.6, bgFill);

  // Dua jalur rel miring di bawah kereta beserta satu bantalan rel horizontal.
  final railPath = ui.Path()
    ..moveTo(17.6, 28.8)
    ..lineTo(13.6, 34.4)
    ..moveTo(26.4, 28.8)
    ..lineTo(30.4, 34.4)
    ..moveTo(15.2, 32.0)
    ..lineTo(28.8, 32.0);
  canvas.drawPath(railPath, railStroke);

  return _finishPictureToPng(recorder, size, size);
}
