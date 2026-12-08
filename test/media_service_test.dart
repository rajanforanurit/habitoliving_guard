import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:habitoliving_shared/services/api/files_api.dart';
import 'package:habitoliving_shared/services/api_client.dart';
import 'package:habitoliving_shared/services/media_service.dart';

void main() {
  final service = MediaService(FilesApi(ApiClient.instance));
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'gallery uses the returned image format when the picker keeps the PNG name',
    () async {
      final temp = await Directory.systemTemp.createTemp('maid-photo-test-');
      addTearDown(() => temp.delete(recursive: true));

      // Android can resize a gallery PNG into JPEG and preserve the old name.
      const jpegHeader = [
        0xff,
        0xd8,
        0xff,
        0xe1,
        0x00,
        0x6a,
        0x45,
        0x78,
        0x69,
        0x66,
      ];
      final photo = await File(
        '${temp.path}/scaled_photo.png',
      ).writeAsBytes(jpegHeader);
      const channel = MethodChannel('plugins.flutter.io/image_picker');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => photo.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

      final picked = (await service.fromGallery(maxSide: 720))!;

      expect(picked.mimeType, 'image/jpeg');
      expect(picked.name, 'scaled_photo.jpg');
      expect(picked.bytes, jpegHeader);
    },
  );
}
