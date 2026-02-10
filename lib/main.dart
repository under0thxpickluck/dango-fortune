import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';

import 'diagnosis/diagnosis_engine.dart';

/// =======================
/// SharedPreferences Keys
/// =======================
const _kInstallId = 'install_id';

const _kDiagDone = 'diag_done';
const _kMainId = 'diag_main_id';
const _kMainLabel = 'diag_main_label';
const _kSubId = 'diag_sub_id';
const _kSubLabel = 'diag_sub_label';
const _kSubPattern = 'diag_sub_pattern';
const _kFinalLabel = 'diag_final_label';

// 将来：課金で true にする（今はロックUIだけ）
const _kPaidRetake = 'paid_retake';

void main() {
  runApp(const DangoFortuneApp());
}

class DangoFortuneApp extends StatelessWidget {
  const DangoFortuneApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '恋愛だんご占い',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.pink),
        useMaterial3: true,
      ),
      home: const BootScreen(),
    );
  }
}

/// =======================
/// Questions JSON Models
/// =======================
class QuizQuestion {
  final int id;
  final String text;
  final List<QuizChoice> choices;

  QuizQuestion({
    required this.id,
    required this.text,
    required this.choices,
  });

  factory QuizQuestion.fromJson(Map<String, dynamic> j) {
    final id = j['id'] as int;
    final text = j['text'] as String;

    final rawChoices = (j['choices'] as Map<String, dynamic>);
    const keys = ['A', 'B', 'C', 'D'];
    for (final k in keys) {
      if (!rawChoices.containsKey(k)) {
        throw FormatException('questions.json: id=$id choices missing key=$k');
      }
    }

    final choices = keys
        .map((k) => QuizChoice(key: k, label: rawChoices[k] as String))
        .toList();

    return QuizQuestion(id: id, text: text, choices: choices);
  }
}

class QuizChoice {
  final String key; // "A" "B" "C" "D"
  final String label;

  QuizChoice({required this.key, required this.label});
}

Future<List<QuizQuestion>> loadQuestionsFromAssets({
  String path = 'assets/config/questions.json',
}) async {
  final s = await rootBundle.loadString(path);
  final decoded = jsonDecode(s);

  final List<dynamic> list;
  if (decoded is List) {
    list = decoded;
  } else if (decoded is Map<String, dynamic> && decoded['questions'] is List) {
    list = decoded['questions'] as List<dynamic>;
  } else {
    throw FormatException('questions.json must be a List or { "questions": [...] }');
  }

  final qs = list
      .map((e) => QuizQuestion.fromJson(e as Map<String, dynamic>))
      .toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  const requiredIds = [
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10,
    11, 12, 13, 14, 15, 16, 17, 18, 19, 20,
  ];
  final gotIds = qs.map((q) => q.id).toSet();
  for (final id in requiredIds) {
    if (!gotIds.contains(id)) {
      throw FormatException('questions.json: missing question id=$id');
    }
  }

  final filtered = qs.where((q) => requiredIds.contains(q.id)).toList()
    ..sort((a, b) => a.id.compareTo(b.id));

  if (filtered.length != 20) {
    throw FormatException('questions.json: expected 20 questions, got ${filtered.length}');
  }
  return filtered;
}

/// =======================
/// Stored Diagnosis (for persistence)
/// =======================
class StoredDiagnosis {
  final String finalLabel;
  final String mainId;
  final String mainLabel;
  final String subId;
  final String subLabel;
  final String subPattern;

  const StoredDiagnosis({
    required this.finalLabel,
    required this.mainId,
    required this.mainLabel,
    required this.subId,
    required this.subLabel,
    required this.subPattern,
  });

  static Future<StoredDiagnosis?> load() async {
    final prefs = await SharedPreferences.getInstance();
    final done = prefs.getBool(_kDiagDone) ?? false;
    if (!done) return null;

    final finalLabel = prefs.getString(_kFinalLabel);
    final mainId = prefs.getString(_kMainId);
    final mainLabel = prefs.getString(_kMainLabel);
    final subId = prefs.getString(_kSubId);
    final subLabel = prefs.getString(_kSubLabel);
    final subPattern = prefs.getString(_kSubPattern);

    if (finalLabel == null ||
        mainId == null ||
        mainLabel == null ||
        subId == null ||
        subLabel == null ||
        subPattern == null) {
      // どれか欠けてたら壊れてるので無効扱い
      return null;
    }

    return StoredDiagnosis(
      finalLabel: finalLabel,
      mainId: mainId,
      mainLabel: mainLabel,
      subId: subId,
      subLabel: subLabel,
      subPattern: subPattern,
    );
  }

  static Future<void> saveFromResult(DiagnosisResult r) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kDiagDone, true);
    await prefs.setString(_kFinalLabel, r.finalLabel);
    await prefs.setString(_kMainId, r.mainId);
    await prefs.setString(_kMainLabel, r.mainLabel);
    await prefs.setString(_kSubId, r.subId);
    await prefs.setString(_kSubLabel, r.subLabel);
    await prefs.setString(_kSubPattern, r.subPattern);
  }

  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kDiagDone);
    await prefs.remove(_kFinalLabel);
    await prefs.remove(_kMainId);
    await prefs.remove(_kMainLabel);
    await prefs.remove(_kSubId);
    await prefs.remove(_kSubLabel);
    await prefs.remove(_kSubPattern);
  }
}

/// =======================
/// Boot Screen
/// =======================
class BootScreen extends StatefulWidget {
  const BootScreen({super.key});

  @override
  State<BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<BootScreen> {
  DiagnosisEngine? engine;
  List<QuizQuestion>? questions;
  String? installId;
  String? err;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    try {
      final e = await DiagnosisEngine.loadFromAssets();

      final prefs = await SharedPreferences.getInstance();
      var id = prefs.getString(_kInstallId);
      id ??= _makeInstallId();
      await prefs.setString(_kInstallId, id);

      final qs = await loadQuestionsFromAssets();

      setState(() {
        engine = e;
        installId = id;
        questions = qs;
      });
    } catch (e) {
      setState(() => err = e.toString());
    }
  }

  String _makeInstallId() {
    final r = Random.secure();
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  @override
  Widget build(BuildContext context) {
    if (err != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('起動エラー')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(err!),
        ),
      );
    }
    if (engine == null || installId == null || questions == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return HomeScreen(
      engine: engine!,
      installId: installId!,
      questions: questions!,
    );
  }
}

/// =======================
/// Home
/// - 診断済みなら「今日の占いへ」
/// - 未診断なら「診断をはじめる」
/// =======================
class HomeScreen extends StatelessWidget {
  final DiagnosisEngine engine;
  final String installId;
  final List<QuizQuestion> questions;

  const HomeScreen({
    super.key,
    required this.engine,
    required this.installId,
    required this.questions,
  });

  Future<bool> _isDiagnosed() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kDiagDone) ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('恋愛だんご占い')),
      body: FutureBuilder<bool>(
        future: _isDiagnosed(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final diagnosed = snap.data!;

          return Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ElevatedButton(
                    child: Text(diagnosed ? '今日の占いへ🔮' : '診断をはじめる🍡'),
                    onPressed: () async {
                      if (!diagnosed) {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => QuizScreen(
                              engine: engine,
                              installId: installId,
                              questions: questions,
                            ),
                          ),
                        );
                        return;
                      }

                      final stored = await StoredDiagnosis.load();
                      if (stored == null) {
                        // 壊れてたら診断へ戻す
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => QuizScreen(
                              engine: engine,
                              installId: installId,
                              questions: questions,
                            ),
                          ),
                        );
                        return;
                      }

                      if (!context.mounted) return;

                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => FortuneScreen(
                            installId: installId,
                            stored: stored,
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  Text(
                    diagnosed
                        ? 'あなたの性格診断は確定済み。\n毎日の運勢を見よう。'
                        : 'まずは20問の性格診断でタイプを決めよう。',
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// =======================
/// Quiz
/// =======================
class QuizScreen extends StatefulWidget {
  final DiagnosisEngine engine;
  final String installId;
  final List<QuizQuestion> questions;

  const QuizScreen({
    super.key,
    required this.engine,
    required this.installId,
    required this.questions,
  });

  @override
  State<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends State<QuizScreen> {
  late final List<QuizQuestion> questions;
  final Map<int, String> answers = {};
  int idx = 0;

  @override
  void initState() {
    super.initState();
    questions = widget.questions;
  }

  Future<void> _pick(String key) async {
    final q = questions[idx];
    setState(() {
      answers[q.id] = key;
    });

    if (idx < questions.length - 1) {
      setState(() => idx++);
      return;
    }

    final result = widget.engine.run(
      answers: answers,
      userSeed: widget.installId,
    );

    // ★ 初回診断を保存（以後は固定）
    await StoredDiagnosis.saveFromResult(result);

    if (!mounted) return;

    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => ResultScreen(
          result: result,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final q = questions[idx];
    final progress = '${idx + 1} / ${questions.length}';

    return Scaffold(
      appBar: AppBar(title: Text('診断中  $progress')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              q.text,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            ...q.choices.map((c) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: ElevatedButton(
                  onPressed: () => _pick(c.key),
                  child: Text(c.label),
                ),
              );
            }),
            const Spacer(),
            if (idx > 0)
              TextButton(
                onPressed: () {
                  setState(() => idx = max(0, idx - 1));
                },
                child: const Text('ひとつ戻る'),
              ),
          ],
        ),
      ),
    );
  }
}

/// =======================
/// Result (性格診断結果)
/// - 下ボタンは「占いへ進む」
/// - 再診断は課金要素なので出さない
/// =======================
class ResultScreen extends StatelessWidget {
  final DiagnosisResult result;
  const ResultScreen({super.key, required this.result});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('結果🍡')),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ===== 上：診断タイトル =====
              Text(
                result.finalLabel,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text('メイン: ${result.mainLabel} (${result.mainId})'),
              Text('サブ: ${result.subLabel} (${result.subId}) / pattern=${result.subPattern}'),

              const SizedBox(height: 16),

              // ===== 中：団子の画像 =====
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  color: const Color(0xFFE5E1E1),
                  child: const AspectRatio(
                    aspectRatio: 1.1, // 画像エリアの比率（好みで調整）
                    child: Center(
                      child: Text('御団子の画像', style: TextStyle(color: Color(0xFF666666))),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 12),

              // ★ 画像の下に「占いに進む」ボタン
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  onPressed: () {
                    // TODO: 占い画面へ
                    // Navigator.push(context, MaterialPageRoute(builder: (_) => FortuneHomeScreen(...)));
                  },
                  child: const Text('占いに進む🔮'),
                ),
              ),

              const SizedBox(height: 24),

              // ===== 下：細かい結果 =====
              _Section(
                title: '細かい占い結果',
                child: Text(
                  'ここにテンプレ＋本文を入れる（性格診断の詳細 / 今日の運勢の前置きなど）',
                  style: const TextStyle(height: 1.6),
                ),
              ),

              const SizedBox(height: 16),

              _Section(
                title: '今日の一言',
                child: const Text('（例）焦りは禁物。小さな安心を積み上げるほど恋が進む。'),
              ),

              const SizedBox(height: 16),

              _Section(
                title: 'ラッキーアクション',
                child: const Text('（例）返信を急がず、落ち着いて一文を丁寧に。'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final Widget child;
  const _Section({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F1F2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE6D6D8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          child,
        ],
      ),
    );
  }
}

/// =======================
/// Fortune Screen (毎日の運勢)
/// - installId + 日付 + 診断結果で固定
/// - 再診断は課金ロック（UIだけ実装）
/// =======================
class FortuneScreen extends StatefulWidget {
  final String installId;
  final StoredDiagnosis stored;

  const FortuneScreen({super.key, required this.installId, required this.stored});

  @override
  State<FortuneScreen> createState() => _FortuneScreenState();
}

class _FortuneScreenState extends State<FortuneScreen> {
  Map<String, dynamic>? fortuneJson;
  String? err;

  @override
  void initState() {
    super.initState();
    _loadFortuneJson();
  }

  Future<void> _loadFortuneJson() async {
    try {
      final s = await rootBundle.loadString('assets/config/fortune_daily.json');
      final j = jsonDecode(s) as Map<String, dynamic>;
      setState(() => fortuneJson = j);
    } catch (e) {
      setState(() => err = e.toString());
    }
  }

  int _stableHash(String s) {
    // FNV-1a (stable)
    var h = 2166136261;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 16777619) & 0x7fffffff;
    }
    return h;
  }

  String _ymd(DateTime d) {
    final y = d.year.toString().padLeft(4, '0');
    final m = d.month.toString().padLeft(2, '0');
    final day = d.day.toString().padLeft(2, '0');
    return '$y$m$day';
  }

  T _pickFromList<T>(List<T> list, int h, int salt) {
    if (list.isEmpty) throw StateError('empty list');
    return list[(h + salt) % list.length];
  }

  @override
  Widget build(BuildContext context) {
    if (err != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('今日の占い🔮')),
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Text('fortune_daily.json 読み込み失敗: $err'),
        ),
      );
    }
    if (fortuneJson == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final now = DateTime.now();
    final ymd = _ymd(now);

    final s = widget.stored;
    final seed = '${widget.installId}|$ymd|${s.mainId}|${s.subId}|${s.subPattern}';
    final h = _stableHash(seed);

    final byMain = (fortuneJson!['by_main'] as Map<String, dynamic>);
    final mainBlock = (byMain[s.mainId] as Map<String, dynamic>?) ?? (byMain['anko'] as Map<String, dynamic>);

    final titleList = (mainBlock['title'] as List).cast<String>();
    final loveList = (mainBlock['love'] as List).cast<String>();
    final actionList = (mainBlock['action'] as List).cast<String>();
    final cautionList = (mainBlock['caution'] as List).cast<String>();

    final bySub = (fortuneJson!['by_sub_pattern'] as Map<String, dynamic>);
    final subBlock = (bySub[s.subPattern] as Map<String, dynamic>?) ?? (bySub['A'] as Map<String, dynamic>);
    final toneList = (subBlock['tone'] as List).cast<String>();
    final luckyList = (subBlock['lucky'] as List).cast<String>();

    final title = _pickFromList(titleList, h, 7);
    final love = _pickFromList(loveList, h, 11);
    final action = _pickFromList(actionList, h, 29);
    final caution = _pickFromList(cautionList, h, 53);
    final tone = _pickFromList(toneList, h, 97);
    final lucky = _pickFromList(luckyList, h, 131);

    return Scaffold(
      appBar: AppBar(
        title: const Text('今日の占い🔮'),
        actions: [
          IconButton(
            tooltip: '診断やり直し（課金）',
            icon: const Icon(Icons.refresh),
            onPressed: () async {
              final prefs = await SharedPreferences.getInstance();
              final paid = prefs.getBool(_kPaidRetake) ?? false;

              if (!paid) {
                if (!context.mounted) return;
                showDialog(
                  context: context,
                  builder: (_) => AlertDialog(
                    title: const Text('診断やり直しは有料です'),
                    content: const Text('診断は一度きりの仕様です。\nやり直し機能は課金で解放されます。'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('閉じる'),
                      ),
                      FilledButton(
                        onPressed: () {
                          // ここは将来：課金処理へ
                          Navigator.pop(context);
                        },
                        child: const Text('課金して解放（未実装）'),
                      ),
                    ],
                  ),
                );
                return;
              }

              // paid == true の場合のみ、リセット可能
              await StoredDiagnosis.clear();
              if (!context.mounted) return;
              Navigator.popUntil(context, (r) => r.isFirst);
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '今日（$ymd）の運勢',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 12),

          Text(
            s.finalLabel,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          Text('メイン: ${s.mainLabel} (${s.mainId})'),
          Text('サブ: ${s.subLabel} (${s.subId}) / pattern=${s.subPattern}'),
          const SizedBox(height: 16),

          _SectionCard(
            title: '今日のムード',
            body: tone,
            chips: ['ラッキー: $lucky'],
          ),
          const SizedBox(height: 12),

          _SectionCard(title: '今日のタイトル', body: title),
          const SizedBox(height: 12),

          _SectionCard(title: '恋愛運メモ', body: love),
          const SizedBox(height: 12),

          _SectionCard(title: 'ラッキー行動', body: action),
          const SizedBox(height: 12),

          _SectionCard(title: '注意点', body: caution),

          const SizedBox(height: 20),
          OutlinedButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('診断結果へ戻る'),
          ),
        ],
      ),
    );
  }
}

/// 小さめの見やすいセクションカード
class _SectionCard extends StatelessWidget {
  final String title;
  final String body;
  final List<String> chips;

  const _SectionCard({
    required this.title,
    required this.body,
    this.chips = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(body),
            if (chips.isNotEmpty) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: chips.map((c) => Chip(label: Text(c))).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
