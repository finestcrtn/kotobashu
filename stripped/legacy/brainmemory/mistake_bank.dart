import 'dart:io';

/// One banked mistake: what the user said, what they should have said, why,
/// an optional topic tag, and how many times it has recurred.
class MistakeEntry {
  MistakeEntry({
    required this.said,
    required this.shouldSay,
    this.why = '',
    this.topic,
    this.count = 1,
  });

  final String said;
  final String shouldSay;
  final String why;
  final String? topic;
  final int count;

  Map<String, dynamic> toJson() => {
        'said': said,
        'should_say': shouldSay,
        if (why.isNotEmpty) 'why': why,
        if (topic != null) 'topic': topic,
        'count': count,
      };

  factory MistakeEntry.fromJson(Map<String, dynamic> j) => MistakeEntry(
        said: j['said'] as String? ?? '',
        shouldSay: j['should_say'] as String? ?? '',
        why: j['why'] as String? ?? '',
        topic: j['topic'] as String?,
        count: (j['count'] as num?)?.toInt() ?? 1,
      );

  bool get isValid => said.trim().isNotEmpty && shouldSay.trim().isNotEmpty;
}

/// The app-owned mistake bank stored at `references/mistakes.md` (a plain
/// markdown file, editable like everything else). It accumulates every mistake
/// the user makes (auto-fed from scene/free summaries and study writes), and
/// study mode drills it. Dedupe merges repeats (count++).
class MistakeBank {
  MistakeBank(this._path);

  final String _path;
  final List<MistakeEntry> entries = [];

  bool get isEmpty => entries.isEmpty;

  /// Absolute path the store reads/writes.
  String get path => _path;

  Future<void> load() async {
    entries.clear();
    final file = File(_path);
    if (!await file.exists()) return;
    final json = _parseMarkdown(await file.readAsString());
    for (final e in json) {
      final entry = MistakeEntry.fromJson(e);
      if (entry.isValid) entries.add(entry);
    }
  }

  /// Adds (or merges, bumping [count]) one mistake.
  void add(MistakeEntry entry) {
    if (!entry.isValid) return;
    final idx = entries.indexWhere(
        (e) => e.said.trim() == entry.said.trim() &&
            e.shouldSay.trim() == entry.shouldSay.trim());
    if (idx >= 0) {
      entries[idx] = MistakeEntry(
        said: entries[idx].said,
        shouldSay: entries[idx].shouldSay,
        why: entry.why.isNotEmpty ? entry.why : entries[idx].why,
        topic: entry.topic ?? entries[idx].topic,
        count: entries[idx].count + 1,
      );
    } else {
      entries.add(entry);
    }
  }

  /// Marks a banked mistake as resolved (the user demonstrated it) and
  /// removes it. Returns the entry removed, if any.
  MistakeEntry? resolve(String said, String shouldSay) {
    final idx = entries.indexWhere((e) =>
        e.said.trim() == said.trim() && e.shouldSay.trim() == shouldSay.trim());
    if (idx < 0) return null;
    return entries.removeAt(idx);
  }

  /// The most frequent entries up to [limit] — what study mode injects.
  List<MistakeEntry> top(int limit) {
    final sorted = [...entries]
      ..sort((a, b) => b.count.compareTo(a.count));
    return sorted.take(limit).toList();
  }

  Future<void> save() async {
    final file = File(_path);
    await file.parent.create(recursive: true);
    await file.writeAsString(toMarkdown());
  }

  /// Markdown form (the human-readable store on disk).
  String toMarkdown() {
    final sb = StringBuffer('# Mistakes (auto)\n');
    for (final e in entries) {
      sb.write('- said「${e.said}」→「${e.shouldSay}」');
      if (e.why.isNotEmpty) sb.write('  why=${e.why}');
      if (e.topic != null && e.topic!.isNotEmpty) sb.write('  topic=${e.topic}');
      sb.writeln('  [x${e.count}]');
    }
    return sb.toString();
  }

  /// The compact block study mode gets in the prompt.
  String promptBlock() {
    final items = top(6);
    if (items.isEmpty) return '';
    final lines = items
        .map((e) => '- 「${e.said}」 should be「${e.shouldSay}」'
            '${e.why.isEmpty ? '' : ' (${e.why})'}')
        .toList();
    return '<mistake-bank>\n${lines.join('\n')}\n</mistake-bank>';
  }

  static List<Map<String, dynamic>> _parseMarkdown(String markdown) {
    final out = <Map<String, dynamic>>[];
    for (final line in markdown.split('\n')) {
      final m = RegExp(
              r'-\s*said「(.+)」→「(.+)」\s*(why=(\S.*?))?\s*(topic=(\S.*?))?\s*\[x(\d+)\]')
          .firstMatch(line);
      if (m == null) continue;
      out.add({
        'said': m.group(1)!.trim(),
        'should_say': m.group(2)!.trim(),
        if (m.group(4) != null && m.group(4)!.trim().isNotEmpty)
          'why': m.group(4)!.trim(),
        if (m.group(6) != null && m.group(6)!.trim().isNotEmpty)
          'topic': m.group(6)!.trim(),
        'count': int.parse(m.group(7) ?? '1'),
      });
    }
    return out;
  }
}