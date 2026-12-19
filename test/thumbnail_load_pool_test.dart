import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/widgets/gated_network_thumbnail.dart';

void main() {
  test('hanya 3 thumbnail dimuat bersamaan, sisanya antre berurutan', () async {
    ThumbnailLoadPool.maxConcurrent = 3;
    final tickets = List.generate(5, (_) => ThumbnailLoadPool.acquire());
    expect(ThumbnailLoadPool.activeCount, 3);
    expect(ThumbnailLoadPool.waitingCount, 2);

    var fourthGranted = false;
    tickets[3].granted.then((_) => fourthGranted = true);
    await Future<void>.delayed(Duration.zero);
    expect(fourthGranted, isFalse);

    tickets[0].release();
    await Future<void>.delayed(Duration.zero);
    expect(fourthGranted, isTrue);
    expect(ThumbnailLoadPool.activeCount, 3);
    expect(ThumbnailLoadPool.waitingCount, 1);

    // A queued ticket that leaves (tile scrolled away) never takes a slot.
    tickets[4].release();
    expect(ThumbnailLoadPool.waitingCount, 0);

    // Releasing twice is harmless.
    tickets[1].release();
    tickets[1].release();
    tickets[2].release();
    tickets[3].release();
    expect(ThumbnailLoadPool.activeCount, 0);
  });
}
