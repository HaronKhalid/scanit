import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:scanit/core/models/models.dart';
import 'package:scanit/features/ocr/ocr_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(MethodChannelOcrService.channelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('BiDi & Arabic/Urdu helpers', () {
    test('detects Arabic and Urdu Unicode characters', () {
      expect(containsArabicOrUrdu('Hello World'), isFalse);
      expect(containsArabicOrUrdu('رسید نمبر 42'), isTrue);
      expect(containsArabicOrUrdu('Invoice معاہدہ'), isTrue);
    });

    test('shouldUseRtlForOcr checks language and script', () {
      expect(
        shouldUseRtlForOcr(language: OcrLanguage.eng, text: 'Hello'),
        isFalse,
      );
      expect(shouldUseRtlForOcr(language: OcrLanguage.urd, text: ''), isTrue);
      expect(
        shouldUseRtlForOcr(language: OcrLanguage.engUrd, text: 'Mixed'),
        isTrue,
      );
      expect(
        shouldUseRtlForOcr(language: OcrLanguage.eng, text: 'اردو'),
        isTrue,
      );
    });
  });

  group('MethodChannelOcrService', () {
    test(
      'ensureInitialized invokes initEngine once and caches state',
      () async {
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              return null;
            });

        final service = MethodChannelOcrService(channel: channel);
        await service.ensureInitialized();
        await service.ensureInitialized();

        expect(calls.length, 1);
        expect(calls.single.method, 'initEngine');
        expect((calls.single.arguments as Map)['language'], 'eng');
      },
    );

    test(
      'recognizeImage parses English LTR & Urdu RTL boxes with clamping',
      () async {
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
              calls.add(call);
              if (call.method == 'recognize') {
                return <String, Object?>{
                  'language': 'eng+urd',
                  'fullText': '  Invoice\nرسید  ',
                  'durationMs': 420,
                  'words': [
                    <String, Object?>{
                      'text': 'Invoice',
                      'left': -0.1,
                      'top': 0.05,
                      'right': 0.35,
                      'bottom': 0.12,
                      'confidence': 105.0,
                      'isRtl': false,
                    },
                    <String, Object?>{
                      'text': 'رسید',
                      'left': 0.7,
                      'top': 0.3,
                      'right': 0.5, // invalid right < left -> clamped to left
                      'bottom': 1.4,
                      'confidence': 88.5,
                      // omit isRtl to test Unicode fallback
                    },
                  ],
                };
              }
              return null;
            });

        final service = MethodChannelOcrService(channel: channel);
        final result = await service.recognizeImage(
          imagePath: '/tmp/page_proc.jpg',
          language: OcrLanguage.engUrd,
        );

        expect(calls.single.method, 'recognize');
        expect(calls.single.arguments, {
          'imagePath': '/tmp/page_proc.jpg',
          'language': 'eng+urd',
        });
        expect(result.language, OcrLanguage.engUrd);
        expect(result.fullText, 'Invoice\nرسید');
        expect(result.durationMs, 420);
        expect(result.words.length, 2);

        final first = result.words[0];
        expect(first.text, 'Invoice');
        expect(first.left, 0.0);
        expect(first.top, 0.05);
        expect(first.right, 0.35);
        expect(first.bottom, 0.12);
        expect(first.confidence, 100.0);
        expect(first.isRtl, isFalse);

        final second = result.words[1];
        expect(second.text, 'رسید');
        expect(second.left, 0.7);
        expect(second.right, 0.7);
        expect(second.bottom, 1.0);
        expect(second.confidence, 88.5);
        expect(second.isRtl, isTrue);
      },
    );

    test('recognizeImage rejects blank path before platform call', () async {
      var called = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            called = true;
            return null;
          });

      final service = MethodChannelOcrService(channel: channel);
      await expectLater(
        () =>
            service.recognizeImage(imagePath: '   ', language: OcrLanguage.eng),
        throwsA(
          isA<OcrException>().having((e) => e.code, 'code', 'INVALID_ARGS'),
        ),
      );
      expect(called, isFalse);
    });

    test('maps PlatformException to OcrException and allows retry', () async {
      var attempt = 0;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            attempt++;
            if (attempt == 1) {
              throw PlatformException(
                code: 'INIT_FAILED',
                message: 'Tessdata missing',
              );
            }
            return null;
          });

      final service = MethodChannelOcrService(channel: channel);
      await expectLater(
        service.ensureInitialized,
        throwsA(
          isA<OcrException>().having((e) => e.code, 'code', 'INIT_FAILED'),
        ),
      );

      // Retry succeeds once error resolves
      await service.ensureInitialized();
      expect(attempt, 2);
    });

    test('dispose sends release and ignores missing plugin', () async {
      final calls = <MethodCall>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return null;
          });

      final service = MethodChannelOcrService(channel: channel);
      await service.dispose();
      expect(calls.single.method, 'release');

      // Also safe when no handler is registered
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      await service.dispose();
    });
  });
}
