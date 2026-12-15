import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The RGBA bytes of the repaint boundary [boundary] finds, rendered at
/// [pixelRatio] from its current layer: a layer that missed a repaint shows
/// its stale picture here.
Future<Uint8List> boundaryBytes(
  WidgetTester tester,
  Finder boundary,
  double pixelRatio,
) async {
  final render = tester.renderObject<RenderRepaintBoundary>(boundary);
  return (await tester.runAsync(() async {
    final image = await render.toImage(pixelRatio: pixelRatio);
    try {
      return await imageBytes(image);
    } finally {
      image.dispose();
    }
  }))!;
}

/// The RGBA bytes of [image].
Future<Uint8List> imageBytes(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

/// The RGBA bytes of what [paint] draws on a [size] logical canvas at
/// [pixelRatio], shifted by [offset] logical pixels, over an opaque
/// [background].
Future<Uint8List> paintedBytes(
  void Function(Canvas canvas, Size size) paint, {
  required Size size,
  required double pixelRatio,
  Offset offset = Offset.zero,
  Color background = const Color(0xFF000000),
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawColor(background, BlendMode.src)
    ..scale(pixelRatio)
    ..translate(offset.dx, offset.dy);
  paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (size.width * pixelRatio).ceil() + 2,
    (size.height * pixelRatio).ceil() + 2,
  );
  try {
    return await imageBytes(image);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// Fails unless [actual] and [expected] are the same bytes, naming how many
/// bytes differ and by how much at most; also fails if [expected] is one
/// flat colour, which would make the comparison prove nothing.
void expectSameBytes(Uint8List actual, Uint8List expected, {String? reason}) {
  expect(actual.length, expected.length, reason: reason);
  var differing = 0;
  var largest = 0;
  for (var i = 0; i < actual.length; i++) {
    final d = (actual[i] - expected[i]).abs();
    if (d == 0) continue;
    differing++;
    if (d > largest) largest = d;
  }
  expect(
    differing,
    0,
    reason: '${reason ?? ''}: $differing bytes differ, by at most $largest',
  );
  var flat = true;
  for (var i = 4; i < expected.length && flat; i++) {
    flat = expected[i] == expected[i % 4];
  }
  expect(flat, isFalse, reason: '${reason ?? ''}: nothing was drawn');
}
