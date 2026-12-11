import 'dart:convert';
import 'dart:typed_data';

/// A bounded bitmap received from the authenticated image gateway.
class GeneratedItemImage {
  final Uint8List _bytes;
  final String mimeType;
  Uint8List get bytes => _bytes.asUnmodifiableView();
  GeneratedItemImage(List<int> bytes, this.mimeType)
    : _bytes = Uint8List.fromList(bytes) {
    final png =
        _bytes.length >= 24 &&
        _bytes.take(8).join(',') == '137,80,78,71,13,10,26,10';
    final jpeg =
        _bytes.length >= 4 &&
        _bytes[0] == 255 &&
        _bytes[1] == 216 &&
        _bytes[2] == 255;
    if (_bytes.length > 5 * 1024 * 1024 ||
        !(mimeType == 'image/png' && png || mimeType == 'image/jpeg' && jpeg)) {
      throw const FormatException('Invalid generated image');
    }
    if (png) {
      final data = ByteData.sublistView(_bytes);
      final width = data.getUint32(16), height = data.getUint32(20);
      if (width < 1 || height < 1 || width > 2048 || height > 2048) {
        throw const FormatException('Image dimensions exceed limit');
      }
    }
  }
  factory GeneratedItemImage.fromJson(Map<String, dynamic> json) {
    final encoded = json['image_base64'];
    if (encoded is! String || encoded.length > 7 * 1024 * 1024) {
      throw const FormatException('Invalid generated image');
    }
    return GeneratedItemImage(
      base64Decode(encoded),
      json['mime_type'] as String,
    );
  }
}
