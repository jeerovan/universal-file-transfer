import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:qr/qr.dart';
import 'package:zxing2/qrcode.dart';

import 'ivory_palette.dart';

const maxImageBytes = 12 * 1024 * 1024;

Uint8List renderCode(String data) {
  final qr = QrImage(
    QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  const scale = 8;
  final side = (qr.moduleCount + 8) * scale;
  final output = img.Image(width: side, height: side);
  // Standard polarity and four clear modules in both appearances.
  img.ColorRgb8 rgb(int c) =>
      img.ColorRgb8((c >> 16) & 255, (c >> 8) & 255, c & 255);
  img.fill(output, color: rgb(Ivory.paper));
  final ink = rgb(Ivory.ink);
  for (var y = 0; y < qr.moduleCount; y++) {
    for (var x = 0; x < qr.moduleCount; x++) {
      if (!qr.isDark(y, x)) continue;
      final left = (4 + x) * scale, top = (4 + y) * scale;
      img.fillRect(
        output,
        x1: left,
        y1: top,
        x2: left + scale - 1,
        y2: top + scale - 1,
        color: ink,
      );
    }
  }
  return img.encodePng(output);
}

String readCode(Uint8List bytes) {
  const invalid = FormatException(
    'Choose a clear PNG or JPEG of the transfer code.',
  );
  if (bytes.isEmpty || bytes.length > maxImageBytes) throw invalid;
  try {
    final img.Decoder decoder = bytes.first == 137
        ? img.PngDecoder()
        : img.JpegDecoder();
    final info = decoder.startDecode(bytes);
    if (info == null ||
        info.width < 21 ||
        info.height < 21 ||
        info.width * info.height > 16000000) {
      throw invalid;
    }
    final image = decoder.decodeFrame(0);
    if (image == null) throw invalid;
    final pixels = image
        .convert(numChannels: 4, format: img.Format.uint8)
        .getBytes(order: img.ChannelOrder.abgr);
    final source = RGBLuminanceSource(
      image.width,
      image.height,
      pixels.buffer.asInt32List(),
    );
    final bitmap = BinaryBitmap(HybridBinarizer(source));
    final reader = QRCodeReader();
    try {
      return reader.decode(bitmap).text;
    } catch (error) {
      // On some exported grids ZXing's perspective transform attempts to
      // convert a non-finite coordinate to an int and throws UnsupportedError.
      if (image.width != image.height ||
          (error is! ReaderException && error is! UnsupportedError)) {
        rethrow;
      }
      final hints = DecodeHints()..put(DecodeHintType.pureBarcode);
      return reader.decode(bitmap, hints: hints).text;
    }
  } catch (_) {
    throw invalid;
  }
}
