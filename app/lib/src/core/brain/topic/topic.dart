// Random-topic openers — the third way to start a chat.
//
// Deliberately the simplest of the three: the app picks ONE topic from a seeded,
// user-editable pool and asks it AS IF THE MODEL HAD SAID IT. There is no
// negotiation, so unlike roleplay there are no hidden tool calls — the user
// never has to approve anything or propose their own scenario. After the
// question, it is an ordinary exchange.
//
// The pool is the same on-disk pattern as the roleplay scenarios
// (`references/topics.jsonl`, one JSON object per line, seeded on first run and
// editable live) so it can be curated the same way.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// One openable topic.
class RpTopic {
  const RpTopic({
    required this.topic,
    required this.question,
    this.target = '',
    this.japanese,
  });

  /// Short label, for debugging and for telling two openers apart.
  final String topic;

  /// The question in the language the learner ALREADY speaks — English for
  /// eng-jp, Russian for ru-en. It is the part the user can read before they
  /// know how to say it themselves.
  final String question;

  /// The same question in the language being LEARNED, shown after it in the same
  /// bubble.
  ///
  /// Named for its role, not its language, because the first version of this
  /// field was called `japanese` and a second language could not fill it. The
  /// JSON key is `target` for the same reason; `japanese` is still accepted when
  /// reading, so an existing `topics.jsonl` keeps working untouched.
  final String target;

  /// The old field, kept only so the JSON key and any existing test keep
  /// resolving. Writing goes through [target] and [toJson].
  final String? japanese;

  /// What is actually shown and spoken. One line, no punctuation gymnastics:
  /// the user reads it as a normal message from the app. A line with no target
  /// text still reads cleanly (no trailing space).
  String get message {
    final t = target.isNotEmpty ? target : (japanese ?? '');
    return t.isEmpty ? question : '$question $t';
  }

  Map<String, dynamic> toJson() => {
        'topic': topic,
        'question': question,
        'target': target.isNotEmpty ? target : (japanese ?? ''),
      };

  /// Null when the question is missing/empty — a malformed line is skipped.
  ///
  /// Accepts `target` and the legacy `japanese`, in that order, so a pack can be
  /// written either way and an existing Japanese file needs no migration.
  static RpTopic? tryParse(Object? v) {
    if (v is! Map) return null;
    final topic = v['topic'];
    final question = v['question'];
    final target = v['target'];
    final legacy = v['japanese'];
    if (question is String && question.trim().isNotEmpty) {
      return RpTopic(
        topic: topic is String && topic.trim().isNotEmpty
            ? topic.trim()
            : question.trim(),
        question: question.trim(),
        target: target is String
            ? target.trim()
            : (legacy is String ? legacy.trim() : ''),
      );
    }
    return null;
  }

  @override
  String toString() => 'RpTopic($topic)';
}

/// Seed list — everyday openers a language learner can actually answer, each
/// open-ended enough to start a real conversation. Written to
/// `references/topics.jsonl` on first run; edit the file live.
const topicSeedJsonl = '''
{"topic":"movies","question":"What movies do you like?","japanese":"どんな映画が好きですか"}
{"topic":"food","question":"What is your favorite food?","japanese":"一番好きな食べ物は何ですか"}
{"topic":"music","question":"What kind of music do you listen to?","japanese":"どんな音楽を聴きますか"}
{"topic":"weekend","question":"What did you do last weekend?","japanese":"先週末は何をしましたか"}
{"topic":"weather","question":"What is the weather like where you are?","japanese":"そちらの天気はどうですか"}
{"topic":"hobbies","question":"What do you like to do in your free time?","japanese":"暇なときは何をしますか"}
{"topic":"travel","question":"Where would you like to travel?","japanese":"どちらへ行きたいですか"}
{"topic":"cooking","question":"Do you cook? What did you make last time?","japanese":"料理はしますか。前回は何を作りましたか"}
{"topic":"pets","question":"Do you have any pets?","japanese":"ペットは飼っていますか"}
{"topic":"books","question":"What are you reading these days?","japanese":"最近は何を読んでいますか"}
{"topic":"seasons","question":"Which season do you like best?","japanese":"一番好きな季節はどれですか"}
{"topic":"morning","question":"What do you do in the morning?","japanese":"朝は何をしていますか"}
{"topic":"work","question":"What do you do for work?","japanese":"どんな仕事をしていますか"}
{"topic":"city","question":"Do you like living in a big city?","japanese":"大きな街に住むのは好きですか"}
{"topic":"sports","question":"Do you play any sports?","japanese":"運動をしていますか"}
{"topic":"coffee","question":"How do you take your coffee?","japanese":"コーヒーはどう飲みますか"}
{"topic":"childhood","question":"What did you like to do as a child?","japanese":"子どものころは何をするのが好きでしたか"}
{"topic":"phone","question":"Could I have your phone number?","japanese":"電話番号を教えてもらえますか"}
{"topic":"shopping","question":"Do you shop online or in stores?","japanese":"ネットと店、どちらで買い物をしますか"}
{"topic":"sleep","question":"What time do you usually go to bed?","japanese":"ふつう何時に寝ますか"}
{"topic":"friends","question":"What do you do with your friends?","japanese":"友達とは普段何をしますか"}
{"topic":"learning","question":"Why are you learning this language?","japanese":"この言語を勉強する理由は何ですか"}
{"topic":"photos","question":"Do you take a lot of photos?","japanese":"写真をたくさん撮りますか"}
{"topic":"walking","question":"Do you prefer walking or taking the train?","japanese":"歩くのと電車に乗るのでは、どちらが好きですか"}
{"topic":"tea","question":"Which do you prefer, tea or coffee?","japanese":"お茶とコーヒーなら、どちらが好きですか"}
{"topic":"festivals","question":"Do you like festivals?","japanese":"お祭りは好きですか"}
{"topic":"drawing","question":"Do you draw or paint?","japanese":"絵を描きますか"}
{"topic":"news","question":"What do you read in the morning?","japanese":"朝は何を読みますか"}
{"topic":"beach","question":"Have you ever been to the beach?","japanese":"海に行ったことがありますか"}
{"topic":"convenience store","question":"What do you buy at a convenience store?","japanese":"コンビニでは何を買いますか"}
{"topic":"night","question":"What do you do late at night?","japanese":"よるは何をしますか"}
{"topic":"flowers","question":"Do you like flowers?","japanese":"花は好きですか"}
{"topic":"games","question":"Do you play video games?","japanese":"ビデオゲームをしますか"}
{"topic":"clothes","question":"What do you like to wear?","japanese":"何を着るのが好きですか"}
{"topic":"commute","question":"How do you get to work?","japanese":"どうやって通勤していますか"}
{"topic":"art","question":"Do you like art?","japanese":"アートは好きですか"}
{"topic":"plans","question":"What are your plans for next month?","japanese":"来月は何をする予定ですか"}
{"topic":"home cooking","question":"Do you like cooking at home?","japanese":"家で料理をするのは好きですか"}
{"topic":"snow","question":"Have you ever seen snow?","japanese":"雪を見たことがありますか"}
{"topic":"smiles","question":"What made you smile today?","japanese":"今日は何が嬉しかったですか"}
{"topic":"morning walk","question":"Do you walk in the morning?","japanese":"朝、散歩をしますか"}
{"topic":"songs","question":"Do you sing, even a little?","japanese":"少しでも歌いますか"}
{"topic":"holidays","question":"What is your favorite holiday?","japanese":"一番好きな祝日は何ですか"}
{"topic":"night city","question":"Do you like walking around at night?","japanese":"夜に散歩するのは好きですか"}
{"topic":"tea ceremony","question":"Have you ever taken part in a tea ceremony?","japanese":"茶道を体験したことがありますか"}
{"topic":"nearby-place","question":"Is there a place nearby you like to visit?","japanese":"近くに、よく行くお気に入りの場所はありますか？"}
{"topic":"recent-learning","question":"What have you learned recently?","japanese":"最近、何か新しいことを学びましたか？"}
{"topic":"relax","question":"What helps you relax after a busy day?","japanese":"忙しい一日のあと、何をするとリラックスできますか？"}
{"topic":"early-or-late","question":"Do you prefer getting up early or staying up late?","japanese":"早起きするのと夜遅くまで起きているのでは、どちらが好きですか？"}
{"topic":"rainy-day","question":"How do you like to spend a rainy day?","japanese":"雨の日はどんなふうに過ごすのが好きですか？"}
{"topic":"new-skill","question":"Is there a skill you'd like to learn?","japanese":"身につけてみたいスキルはありますか？"}
{"topic":"local-recommendation","question":"What place nearby would you recommend to a visitor?","japanese":"この近くで、訪れた人におすすめしたい場所はどこですか？"}
{"topic":"signature-dish","question":"What is a dish you can cook well?","japanese":"得意料理は何ですか？"}
{"topic":"stay-fit","question":"What do you do to stay fit?","japanese":"健康のために、普段どんな運動をしていますか？"}
{"topic":"solo-time","question":"What do you enjoy doing when you have time to yourself?","japanese":"一人の時間には、何をするのが好きですか？"}
{"topic":"birthday","question":"How do you like to celebrate your birthday?","japanese":"誕生日はどんなふうにお祝いするのが好きですか？"}
{"topic":"household-chores","question":"Which household chore do you dislike the most?","japanese":"家事の中で、一番嫌いなものは何ですか？"}
{"topic":"planning-style","question":"Do you prefer planning ahead or being spontaneous?","japanese":"前もって計画するのと、その場で決めるのでは、どちらが好きですか？"}
{"topic":"laughter","question":"What made you laugh recently?","japanese":"最近、何がきっかけで笑いましたか？"}
{"topic":"try-something","question":"What is something you'd like to try someday?","japanese":"いつかやってみたいことはありますか？"}
{"topic":"quiet-or-lively","question":"Do you prefer quiet places or lively ones?","japanese":"静かな場所とにぎやかな場所なら、どちらが好きですか？"}
{"topic":"special-occasions","question":"How do you usually celebrate special occasions?","japanese":"特別な日は、普段どんなふうにお祝いしますか？"}
{"topic":"everyday-carry","question":"What is one thing you always take with you?","japanese":"いつも持ち歩いているものは何ですか？"}
{"topic":"simple-meal","question":"What simple meal do you enjoy?","japanese":"手軽に作れて好きな料理は何ですか？"}
{"topic":"unexpected-free-hour","question":"What do you like to do when you unexpectedly have an hour free?","japanese":"急に一時間空いたら、何をして過ごしたいですか？"}
''';

/// Loads (seeding on first run) the topic pool from `<refsDir>/topics.jsonl`.
/// Malformed lines are skipped.
Future<List<RpTopic>> loadTopics(String refsDir,
    {bool seedIfMissing = true, String? seed}) async {
  try {
    final file = File('$refsDir/topics.jsonl');
    // [seed] is the CALLING PACK's topics. Writing `topicSeedJsonl` — the
    // Japanese const — into any other pack's folder put 45 Japanese questions
    // in front of a Russian learner, and the userOwned rule then PROTECTED them,
    // so the file had to be deleted by hand before the real one could land.
    //
    // A BLANK seed writes nothing at all rather than an empty file: an empty
    // pool is a clear "No topics available" in the UI, while 45 topics in the
    // wrong language is a lesson in the wrong language.
    final text = (seed ?? topicSeedJsonl).trimLeft();
    if (!await file.exists() && seedIfMissing && text.trim().isNotEmpty) {
      await file.parent.create(recursive: true);
      await file.writeAsString(text);
    }
    if (!await file.exists()) return const [];
    final out = <RpTopic>[];
    final lines = await file.readAsLines();
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      try {
        final parsed = RpTopic.tryParse(jsonDecode(line));
        if (parsed != null) out.add(parsed);
      } catch (_) {}
    }
    return out;
  } catch (_) {
    return const [];
  }
}

/// Random pick from the pool (any non-empty list).
RpTopic pickRandomTopic(List<RpTopic> pool, [Random? rng]) {
  final r = rng ?? Random();
  return pool[r.nextInt(pool.length)];
}
