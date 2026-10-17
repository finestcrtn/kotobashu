import 'package:flutter_test/flutter_test.dart';
import 'package:kotoba/src/core/brain/context/brain_context.dart';
import 'package:kotoba/src/core/brain/memory/user_profile_file.dart';

void main() {
  group('BrainContext', () {
    test('build includes master prompt, env, user-info and references', () {
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile\n\n- Level: 2\n- Goals: understand '
            'anime\n\n## Learning history (auto)\n- topics: café, travel',
        modelId: 'big-pickle',
        now: DateTime.utc(2026, 8, 26),
        availableReferences:
            '<available-references>\n- test_skill (skills/test_skill.md): '
            'use when zebra.\n</available-references>',
      );

      expect(prompt, contains('You are Kotobashu'));
      expect(prompt, contains('Today: 2026-08-26'));
      expect(prompt, contains('Model: big-pickle'));
      expect(prompt, contains('<user-info>'));
      expect(prompt, contains('- Level: 2'));
      expect(prompt, contains('- topics: café, travel'));
      expect(prompt, contains('</available-references>'));
      // user-info comes before the references block (position of the entry)
      expect(
        prompt.indexOf('<user-info>'),
        lessThan(prompt.indexOf('test_skill (skills/test_skill.md)')),
      );
    });

    test('userInfoBlock renders the file content verbatim', () {
      final block = BrainContext.userInfoBlock(
        '# User profile\n\n## Learning history (auto)\n- topics: verbs',
      );
      expect(block, startsWith('<user-info>'));
      expect(block, contains('- topics: verbs'));
      expect(block, endsWith('</user-info>'));
    });

    test('empty user info omits the block', () {
      expect(BrainContext.userInfoBlock(''), isEmpty);
      expect(BrainContext.userInfoBlock('   '), isEmpty);
    });

    test('env block falls back to today when no date given', () {
      final env = BrainContext.envBlock(modelId: 'local Gemma');
      expect(env, startsWith('<env>'));
      expect(env, contains('Today:'));
      expect(env, contains('Model: local Gemma'));
      expect(env, endsWith('</env>'));
    });

    test('default template is usable standalone', () {
      final block = BrainContext.userInfoBlock(
        UserProfileFile.defaultTemplate,
      );
      expect(block, contains('## Learning history (auto)'));
    });

    test('appends available-references block with closing tag only when given',
        () {
      final prompt = BrainContext.build(
        userInfoMarkdown: UserProfileFile.defaultTemplate,
      );
      expect(prompt, isNot(contains('</available-references>')));

      final withRefs = BrainContext.build(
        userInfoMarkdown: UserProfileFile.defaultTemplate,
        availableReferences:
            '<available-references>\n- a (a.md)\n</available-references>',
      );
      expect(withRefs, contains('</available-references>'));
    });

    test('persistent rule blocks sit right after the master prompt', () {
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile',
        persistentRules: '<persistent:angry>\nReply angrily.\n</persistent:angry>',
      );

      expect(prompt, contains('<persistent:angry>'));
      expect(prompt, contains('Reply angrily.'));
      // Rule comes before the <env> block.
      expect(
        prompt.indexOf('<persistent:angry>'),
        lessThan(prompt.indexOf('<env>')),
      );
    });

    test('persistent rule blocks omitted when empty', () {
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile',
      );
      expect(prompt, isNot(contains('<persistent:')));
    });

    test('mode block is injected right after the master prompt', () {
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile',
        modeBlock: '<mode:learn>\nTeacher rules.\n</mode:learn>',
        persistentRules: '<persistent:angry>\nAngry.\n</persistent:angry>',
      );
      expect(prompt, contains('<mode:learn>'));
      expect(prompt, contains('Teacher rules.'));
      expect(prompt.indexOf('<mode:learn>'), lessThan(prompt.indexOf('<env>')));
      expect(
          prompt.indexOf('<mode:learn>'),
          lessThan(prompt.indexOf('<persistent:angry>')));
    });

    test('mode block omitted when not provided', () {
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile',
      );
      expect(prompt, isNot(contains('<mode:')));
    });

    test('cefr block renders after user-info when provided', () {
      final prompt = BrainContext.build(
        userInfoMarkdown: '# User profile',
        cefr: 'CEFR 1: maximum 10 words per sentence.',
      );

      expect(prompt, contains('maximum 10 words per sentence.'));
      // The <cefr> BLOCK (with newline, the actual injected block) appears
      // after <user-info>. The format reminder may mention <cefr> as text.
      expect(prompt, contains('<cefr>\n'));
      expect(
        prompt.indexOf('<cefr>\n'),
        greaterThan(prompt.indexOf('<user-info>')),
      );
    });

    test('cefr block omitted when empty', () {
      final prompt = BrainContext.build(userInfoMarkdown: '# User profile');
      // The <cefr>...</cefr> block should NOT be present as a section.
      // The format reminder may reference <cefr> in its text, so check for
      // the actual block wrapper: <cefr>\n (the block starts with a newline).
      expect(prompt, isNot(contains('<cefr>\nCEFR')));
    });
  });
}