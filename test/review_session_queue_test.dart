import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:word_down/services/progress_service.dart';
import 'package:word_down/services/review_question_service.dart';

class FakePathProviderPlatform extends PathProviderPlatform {
  final String tempDir;
  FakePathProviderPlatform(this.tempDir);

  @override
  Future<String?> getApplicationDocumentsPath() async => tempDir;

  @override
  Future<String?> getApplicationSupportPath() async => tempDir;

  @override
  Future<String?> getTemporaryPath() async => tempDir;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('worddown_review_test_');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir.path);
    final progress = ProgressService();
    progress.resetForTesting();

    final past = DateTime.now().subtract(const Duration(hours: 1)).toIso8601String();
    progress.mergeFromCloud(
      cloudProgressMap: {
        '101': {
          'WordId': 101,
          'RememberCount': 1,
          'PracticeDue': past,
        },
        '102': {
          'WordId': 102,
          'RememberCount': 1,
          'PracticeDue': past,
        },
      },
    );
  });

  tearDown(() async {
    ReviewQuestionService().endReviewSession();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  test('ReviewQuestionService locks queue during active session', () {
    final service = ReviewQuestionService();

    // 1. Prepare session before opening
    service.prepareReviewSession();
    expect(service.currentSessionQueue.length, 2);

    // 2. Start review session (locks queue)
    service.startReviewSession();
    expect(service.isSessionActive, isTrue);
    final initialIds = service.currentSessionQueue.map((w) => w.wordId).toList();

    // 3. Simulate answering word 101: it is reviewed and its practiceDue moves to the future
    final progress = ProgressService();
    progress.getProgress(101)?.practiceDue = DateTime.now().add(const Duration(days: 1));
    expect(progress.dueWords.length, 1);

    // 4. Background event calls prepareReviewSession() (e.g. from HomeScreen sync listener)
    service.prepareReviewSession();

    // 5. The active review session queue MUST NOT mutate or shrink
    expect(service.currentSessionQueue.length, 2);
    expect(service.currentSessionQueue.map((w) => w.wordId).toList(), initialIds);

    // 6. Ending session unlocks and clears session queue
    service.endReviewSession();
    expect(service.isSessionActive, isFalse);
    expect(service.currentSessionQueue.isEmpty, isTrue);

    // 7. Subsequent prepare reflects updated due count
    service.prepareReviewSession();
    expect(service.currentSessionQueue.length, 1);
  });
}
