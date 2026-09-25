/// Per-level curriculum files seeded into `references/curriculum/l<level>.md`
/// on first run (editable live, discovered by the reference library with
/// `triggers`, so the moment the user mentions a topic it is auto-preloaded).
///
/// `learn` mode reads these to choose/teach a topic. Topics are concrete and
/// drillable; each has a short "teach" frame.
const _level0 = '''
---
name: level_0_curriculum
description: Beginner curriculum (level 0) — basic survival Japanese topics to teach on request.
triggers: ["greetings", "挨拶", "self introduction", "自己紹介", "numbers", "数字", "counters", "particles", "助詞", "desu-masu", "です・ます"]
---
# Level 0 curriculum (≈ A1−)
Topics to teach, each with a short lesson frame.

1. Greetings & self-introduction
   - Teach: はじめまして。_(name)_です。よろしくお願いします。
   - Drill: ask the user to introduce themselves in one line.
2. Numbers 0–100
   - Teach 一・二・三… and ひとつ/ふたつ counters for objects.
   - Drill: "how do you say 42 oranges?".
3. 「です・ます」 politeness
   - Teach です (is) / ます (verb) endings.
   - Drill: change a casual sentence to polite (ポールは先生だ → ポールは先生です).
4. Basic particles は・を
   - Teach: は marks topic, を marks the object.
   - Drill: fix パンの食べます → パンを食べます.
''';

const _level1 = '''
---
name: level_1_curriculum
description: Elementary curriculum (level 1, ≈A1.5–A2) — topics to teach on request.
triggers: ["te-form", "て形", "present/past", "present", "past", "た形", "potential", "できます", "want", "たい", "verbs", "動詞", "い-adj", "な-adj", "adjective", "形容詞", "go/come/return", "行きます"]
---
# Level 1 curriculum (≈ A1.5–A2)
1. て-form
   - Teach formation (買う→買って, 食べる→食べて, する→して) + use to connect verbs.
   - Drill: "ask me to 買って ください construction".
2. Past tense (ました / た)
   - Teach 行きました / 行った.
   - Drill: tell me yesterday's routine in the past.
3. たい (want to) + できます (can)
   - Teach 〜たいです / 〜できます.
   - Drill: "say you can swim and want to go to the sea".
4. Adjectives (い/な)
   - Teach 高い/静かな stems + 〜くない/〜じゃない negatives.
   - Drill: describe your town with two adjectives, then negate.
''';

const _level2 = '''
---
name: level_2_curriculum
description: Intermediate curriculum (level 2, ≈B1) — topics to teach on request.
triggers: ["conditionals", "たら", "ば-form", "if", "passive", "受身形", "causative", "使役", "keigo", "敬語", "looks like", "そう", "seems", "transitive", "他動詞", "intransitive", "自動詞"]
---
# Level 2 curriculum (≈ B1)
1. Conditionals たら/ば
   - Teach 雨が降ったら… / 〜ば construction + nuance.
   - Drill: "if it rains tomorrow, what will you do?".
2. Passive 受身形
   - Teach 食べられる/呼ばれる.
   - Drill: turn "everyone likes me" into passive-limited Japanese (no one likes being scolded → 叱られる).
3. 〜そう/〜よう (seems/looks like)
   - Teach おいしそう / 雨が降りそう.
   - Drill: describe a delicious-looking cake and a likely storm.
4. Casual vs formal register
   - Teach when to drop polite forms; rephrase practice.
''';

const _level3 = '''
---
name: level_3_curriculum
description: Upper-intermediate curriculum (level 3, ≈B2+) — topics to teach on request.
triggers: ["keigo", "敬語", "humble", "humble form", "polite", "nuance", "nuances", "euphemism", "婉曲", "idioms", "慣用句", "quotation", "と言う", "reported speech"]
---
# Level 3 curriculum (≈ B2+)
1. Keigo 敬語 (humble/polite)
   - Teach 伺う/申す vs いただく and when to use them.
   - Drill: rephrase a request politely for a customer.
2. Reported speech と言う
   - Teach 彼は行くと言った.
   - Drill: report what three people said.
3. Nuance & euphemism
   - Teach ちょっと/そのうち/けっこう as softeners.
   - Drill: soften a refusal naturally.
4. Idioms & proverbs
   - Teach a few (花より団子, 犬も歩けば棒に当たる) and drill using one in context.
''';

/// Returns the default body (including front-matter) for `references/curriculum/l$level.md`.
String curriculumSeed(int level) => switch (level) {
      0 => _level0,
      1 => _level1,
      2 => _level2,
      3 => _level3,
      _ => _level0,
    };