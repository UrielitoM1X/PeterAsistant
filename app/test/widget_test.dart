import 'package:flutter_test/flutter_test.dart';
import 'package:peter_os/main.dart';

void main() {
  testWidgets('Phase 0 Spike renders navigation tabs cleanly', (tester) async {
    await tester.pumpWidget(const PeterOsSpikeApp());
    await tester.pump();

    expect(find.text('Peter OS - Phase 0 Validation Spike'), findsOneWidget);
    expect(find.text('Health Connect'), findsOneWidget);
    expect(find.text('Syncthing JSONL'), findsOneWidget);

    await tester.tap(find.text('Syncthing JSONL'));
    await tester.pumpAndSettle();

    expect(find.text('Syncthing Shared Folder Configuration'), findsOneWidget);
  });
}
