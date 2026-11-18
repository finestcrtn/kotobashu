// The "add model" + button used to do nothing: a TextEditingController was
// created but never attached to a field, so _addModel always read empty text
// and returned. Combined with "at least one model required", that made it
// impossible to add a provider at all. These tests pin the repair:
//  - a new provider shows ONE empty model field without tapping +
//  - + appends more fields; each is editable and selectable
//  - a provider can be saved from the first field alone (no + needed)
//  - the first field is validated as required
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/llm/llm_provider.dart';
import 'package:kotoba/src/features/chat/provider_settings.dart';

void main() {
  MaterialApp host(void Function(LlmProvider?) onResult) => MaterialApp(
    home: Builder(
      builder: (context) => ElevatedButton(
        onPressed: () async {
          final result = await Navigator.of(context).push<LlmProvider>(
            MaterialPageRoute(builder: (_) => const ProviderEditPage()),
          );
          onResult(result);
        },
        child: const Text('open'),
      ),
    ),
  );

  Future<void> open(
    WidgetTester tester,
    void Function(LlmProvider?) onResult,
  ) async {
    await tester.pumpWidget(host(onResult));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('a new provider has one empty model field already', (
    tester,
  ) async {
    await open(tester, (_) {});
    // One field labelled "Model" (not "Model 2"), and no "remove" buttons.
    expect(
      find.byWidgetPredicate(
        (w) => w is InputDecorator && w.decoration.labelText == 'Model',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('add-model-button')), findsOneWidget);
    expect(find.byIcon(Icons.close), findsNothing);
  });

  testWidgets('+ adds more model fields, each editable', (tester) async {
    await open(tester, (_) {});
    final plus = find.byKey(const ValueKey('add-model-button'));
    await tester.tap(plus);
    await tester.pump();
    await tester.tap(plus);
    await tester.pump();
    // "Model", "Model 2", "Model 3".
    expect(
      find.byWidgetPredicate(
        (w) =>
            w is InputDecorator &&
            (w.decoration.labelText == 'Model' ||
                (w.decoration.labelText?.startsWith('Model ') ?? false)),
      ),
      findsNWidgets(3),
    );
    expect(
      find.byIcon(Icons.close),
      findsNWidgets(2),
      reason: 'the first field must stay, so only 2 removals are offered',
    );

    // Type into the three fields and check the texts landed.
    final fields = find.byType(TextFormField);
    // Name, Base URL, API Key, then the 3 model fields.
    await tester.enterText(fields.at(3), 'gpt-4o');
    await tester.enterText(fields.at(4), 'gpt-4o-mini');
    await tester.enterText(fields.at(5), 'o1');
    await tester.pump();
    expect(find.text('gpt-4o'), findsOneWidget);
    expect(find.text('gpt-4o-mini'), findsOneWidget);
    expect(find.text('o1'), findsOneWidget);
  });

  testWidgets('a provider can be saved from the first model field alone', (
    tester,
  ) async {
    LlmProvider? saved;
    await open(tester, (p) => saved = p);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'OpenRouter');
    await tester.enterText(fields.at(1), 'https://openrouter.ai/api/v1');
    await tester.enterText(fields.at(2), 'sk-test');
    await tester.enterText(fields.at(3), 'deepseek/deepseek-chat');
    await tester.pump();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull, reason: 'no plus tap was needed to save');
    expect(saved!.name, 'OpenRouter');
    expect(saved!.baseUrl, 'https://openrouter.ai/api/v1');
    expect(saved!.apiKey, 'sk-test');
    expect(saved!.models, ['deepseek/deepseek-chat']);
    expect(saved!.activeModel, 'deepseek/deepseek-chat');
  });

  testWidgets('saving with an empty model field shows a validation error', (
    tester,
  ) async {
    LlmProvider? saved;
    await open(tester, (p) => saved = p);

    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'OpenRouter');
    await tester.enterText(fields.at(1), 'https://openrouter.ai/api/v1');
    // Leave the model field empty.
    await tester.tap(find.text('Save'));
    await tester.pump();

    expect(saved, isNull);
    expect(find.text('Add at least one model'), findsOneWidget);
  });

  testWidgets('selecting a second model makes it the active model', (
    tester,
  ) async {
    LlmProvider? saved;
    await open(tester, (p) => saved = p);

    await tester.tap(find.byKey(const ValueKey('add-model-button')));
    await tester.pump();
    final fields = find.byType(TextFormField);
    await tester.enterText(fields.at(0), 'P');
    await tester.enterText(fields.at(1), 'https://x');
    await tester.enterText(fields.at(3), 'first-model');
    await tester.enterText(fields.at(4), 'second-model');
    // Pick the radio for the second model.
    await tester.tap(find.byType(Radio<int>).at(1));
    await tester.pump();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(saved, isNotNull);
    expect(saved!.models, ['first-model', 'second-model']);
    expect(saved!.activeModel, 'second-model');
  });
}
