import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'tabs/dashboard_tab.dart';
import 'tabs/add_task_tab.dart';
import 'tabs/history_tab.dart';
import 'rating.dart';


class Task {
  final String title;
  final String description;
  final double durationHours;
  final String difficulty;
  final bool done;
  final bool rewardedLifetime;

  Task({
    required this.title,
    required this.description,
    required this.durationHours,
    required this.difficulty,
    required this.done,
    required this.rewardedLifetime,
  });

  factory Task.fromFirestore(Map<String, dynamic> data) {
    return Task(
      title: (data['title'] as String?) ?? '',
      description: (data['description'] as String?) ?? '',
      durationHours: (data['durationHours'] as num?)?.toDouble() ?? 0.0,
      difficulty: (data['difficulty'] as String?) ?? 'C',
      done: (data['done'] as bool?) ?? false,
      rewardedLifetime: (data['rewardedLifetime'] as bool?) ?? false,
    );
  }

  Map<String, dynamic> toFirestore() {
    return {
      'title': title,
      'description': description,
      'durationHours': durationHours,
      'difficulty': difficulty,
      'done': done,
      'rewardedLifetime': rewardedLifetime,
    };
  }
}

double xpFactor(String difficulty) {
  switch (difficulty) {
    case 'A':
      return 5.0;
    case 'B':
      return 3.0;
    case 'C':
      return 2.0;
    case 'D':
      return 1.0;
    default:
      return 1.0;
  }
}

const double maxHoursPerTask = 12.0;

double xpForTask(Task task) {
  final hours = task.durationHours.clamp(0.0, maxHoursPerTask);
  return hours * xpFactor(task.difficulty);
}

double sumXpAllTasks(
  Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
) {
  double total = 0.0;
  for (final d in docs) {
    final task = Task.fromFirestore(d.data());
    total += xpForTask(task);
  }
  return total;
}

double sumXpDoneTasks(
  Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
) {
  double total = 0.0;
  for (final d in docs) {
    final task = Task.fromFirestore(d.data());
    if (task.done) total += xpForTask(task);
  }
  return total;
}

double sumXpDoneUncredited(
  Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
) {
  double total = 0.0;
  for (final d in docs) {
    final task = Task.fromFirestore(d.data());
    if (task.done && !task.rewardedLifetime) {
      total += xpForTask(task);
    }
  }
  return total;
}

double sumXpUncreditedHistory(
  Iterable<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
) {
  double total = 0.0;
  for (final d in docs) {
    final task = Task.fromFirestore(d.data());
    if (!task.rewardedLifetime) {
      total += xpForTask(task);
    }
  }
  return total;
}

const double levelBase = 8;
const double levelGrowth = 2;

double xpNeededForLevel(int level) {
  return levelBase + (level - 1) * levelGrowth;
}

class LevelInfo {
  final int level;
  final double inLevelXp;
  final double needXp;
  const LevelInfo(this.level, this.inLevelXp, this.needXp);
}

LevelInfo levelInfoFromTotalXp(double totalXp) {
  int lvl = 1;
  double need = xpNeededForLevel(lvl);
  double remaining = totalXp;
  while (remaining >= need) {
    remaining -= need;
    lvl += 1;
    need = xpNeededForLevel(lvl);
  }
  return LevelInfo(lvl, remaining, need);
}
///////////////////////////////////////////////////////////////////////

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  late final CollectionReference<Map<String, dynamic>> tasksRef;
  late final CollectionReference<Map<String, dynamic>> historyRoot;
  late final DocumentReference<Map<String, dynamic>> userRef;

  RatingService? _rating;

  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _historySub;
  bool _crediting = false;

  @override
  void initState() {
    super.initState();
    final uid = FirebaseAuth.instance.currentUser!.uid;

    userRef = FirebaseFirestore.instance.collection('users').doc(uid);
    tasksRef = userRef.collection('tasks');
    historyRoot = userRef.collection('history');

    userRef.set({'lifetimeXp': FieldValue.increment(0)}, SetOptions(merge: true));

    RatingService.instance().then((svc) async {
      _rating = svc;
      await _rating!.touchDecay();
      if (mounted) setState(() {});
    });

    _rolloverCompletedTasksOnce();
    _syncHistoryCredit();
    _historySub = historyRoot.snapshots().listen((_) {
      _syncHistoryCredit();
    });
  }

  @override
  void dispose() {
    _historySub?.cancel();
    super.dispose();
  }

  Future<void> _rolloverCompletedTasksOnce() async {
    final today = todayStr();
    final qs = await tasksRef.get();
    final batch = FirebaseFirestore.instance.batch();

    for (final d in qs.docs) {
      final m = d.data();
      final bool done = (m['done'] as bool?) ?? false;
      if (!done) continue;

      final rewardedOn = (m['rewardedOn'] as String?) ?? today;
      if (rewardedOn == today) {
        continue;
      }

      final dayRef = historyRoot.doc(rewardedOn);
      batch.set(dayRef, {'date': rewardedOn}, SetOptions(merge: true));
      final taskRef = dayRef.collection('tasks').doc(d.id);
      batch.set(taskRef, {...m, 'rewardedOn': rewardedOn}, SetOptions(merge: true));
      batch.delete(d.reference);
    }
    await batch.commit();
  }

  Future<void> _syncHistoryCredit() async {
    if (_crediting) return;
    _crediting = true;
    try {
      final daysSnap = await historyRoot.get();
      double deltaTotal = 0.0;
      final batch = FirebaseFirestore.instance.batch();

      for (final dayDoc in daysSnap.docs) {
        final dayData = dayDoc.data();
        final creditedXp = (dayData['creditedXp'] as num?)?.toDouble() ?? 0.0;

        final tasksSnap = await dayDoc.reference.collection('tasks').get();
        double sumForDayAll = 0.0;
        final List<DocumentReference<Map<String, dynamic>>> newlyCredited = [];

        for (final t in tasksSnap.docs) {
          final task = Task.fromFirestore(t.data());
          sumForDayAll += xpForTask(task);

          final alreadyLifetime = task.rewardedLifetime;
          if (!alreadyLifetime) {
            newlyCredited.add(t.reference);
          }
        }

        final delta = sumForDayAll - creditedXp;
        if (delta > 0.0001) {
          deltaTotal += delta;

          batch.set(dayDoc.reference, {'creditedXp': sumForDayAll}, SetOptions(merge: true));

          for (final ref in newlyCredited) {
            batch.set(ref, {'rewardedLifetime': true}, SetOptions(merge: true));
          }
        }
      }

      if (deltaTotal > 0.0001) {
        batch.update(userRef, {'lifetimeXp': FieldValue.increment(deltaTotal)});
      }
      await batch.commit();
    } catch (e) {
      debugPrint('_syncHistoryCredit failed: $e');
    } finally {
      _crediting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        /*
        floatingActionButton: FloatingActionButton(
          onPressed: _testRolloverNow,
          tooltip: 'Test rollover (move done quests to Quest Log)',
          child: const Icon(Icons.archive),
        ),
        */
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: (_rating == null)
                    ? const SizedBox(height: 64)
                    : _Header(
                        tasksRef: tasksRef,
                        rating: _rating!,
                        userRef: userRef,
                        historyRoot: historyRoot,
                      ),
              ),
              const TabBar(
                isScrollable: false,
                tabs: [
                  Tab(text: 'Quest Board'),
                  Tab(text: 'Add Quest'),
                  Tab(text: 'Quest Log'),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: TabBarView(
                  children: [
                    DashboardTab(tasksRef: tasksRef, userRef: userRef),
                    AddTaskTab(tasksRef: tasksRef),
                    HistoryTab(historyRoot: historyRoot, tasksRef: tasksRef),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// -------------------- Header --------------------
class _Header extends StatefulWidget {
  final CollectionReference<Map<String, dynamic>> tasksRef;
  final RatingService rating;
  final DocumentReference<Map<String, dynamic>> userRef;
  final CollectionReference<Map<String, dynamic>> historyRoot;
  const _Header({
    required this.tasksRef,
    required this.rating,
    required this.userRef,
    required this.historyRoot,
  });

  @override
  State<_Header> createState() => _HeaderState();
}

class _HeaderState extends State<_Header> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: widget.tasksRef.snapshots(),
            builder: (context, snap) {
              final docs = snap.data?.docs ?? const [];
              final totalTasks = docs.length;
              final doneTasks =
                  docs.where((d) => (d.data()['done'] as bool?) == true).length;

              final xpAll = sumXpAllTasks(docs);
              final xpDone = sumXpDoneTasks(docs);

              final questProgress =
                  xpAll <= 0 ? 0.0 : (xpDone / xpAll).clamp(0.0, 1.0);
              final pctProgressBar = (questProgress * 100).round();

              int one = pctProgressBar;

              return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                stream: widget.userRef.snapshots(),
                builder: (context, userSnap) {
                  final lifetimeXp =
                      (userSnap.data?.data()?['lifetimeXp'] as num?)
                              ?.toDouble() ??
                          0.0;
                  final todayUncreditedXp = sumXpDoneUncredited(docs);

                  final todayRef =
                      widget.historyRoot.doc(todayStr()).collection('tasks');
                  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: todayRef.snapshots(),
                    builder: (context, hSnap) {
                      final hDocs = hSnap.data?.docs ?? const [];
                      final todayHistoryXp = sumXpUncreditedHistory(hDocs);

                      final totalXpForLevel =
                          lifetimeXp + todayUncreditedXp + todayHistoryXp;
                      final info = levelInfoFromTotalXp(totalXpForLevel);

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Welcome, Adventurer 👋',
                              style: TextStyle(
                                  fontSize: 20, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          StreamBuilder<({double rating, String title})>(
                            stream: widget.rating.watch(),
                            builder: (context, rsSnap) {
                              final r = rsSnap.data?.rating ?? 0.0;
                              final t = rsSnap.data?.title ?? 'Novize';
                              return Text(
                                'Title: $t • ${r.toStringAsFixed(0)} pts',
                                style:
                                    TextStyle(color: cs.onSurfaceVariant),
                              );
                            },
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Current XP: ${info.inLevelXp.toStringAsFixed(1)}  •  Next Lv: ${info.needXp.toStringAsFixed(0)} XP',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            totalTasks == 0
                                ? 'No quests yet  •  Progress: $pctProgressBar%'
                                : 'Quests: $doneTasks / $totalTasks  •  Progress: $pctProgressBar%',
                            style: TextStyle(color: cs.onSurfaceVariant),
                          ),
                          const SizedBox(height: 6),
                          TweenAnimationBuilder<double>(
                            tween: Tween<double>(end: questProgress),
                            duration: const Duration(milliseconds: 600),
                            curve: Curves.easeInOutCubic,
                            builder: (context, value, _) =>
                                FancyProgressBar(progress: value, height: 8),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          ),
        ),

        const SizedBox(width: 16),

        StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
          stream: widget.tasksRef.snapshots(),
          builder: (context, snap) {
            final docs = snap.data?.docs ?? const [];
            return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: widget.userRef.snapshots(),
              builder: (context, userSnap) {
                final lifetimeXp =
                    (userSnap.data?.data()?['lifetimeXp'] as num?)
                            ?.toDouble() ??
                        0.0;
                final todayUncreditedXp = sumXpDoneUncredited(docs);

                final todayRef =
                    widget.historyRoot.doc(todayStr()).collection('tasks');
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: todayRef.snapshots(),
                  builder: (context, hSnap) {
                    final hDocs = hSnap.data?.docs ?? const [];
                    final todayHistoryXp = sumXpUncreditedHistory(hDocs);

                    final totalXpForLevel =
                        lifetimeXp + todayUncreditedXp + todayHistoryXp;
                    final info = levelInfoFromTotalXp(totalXpForLevel);
                    final progress = info.needXp == 0
                        ? 0.0
                        : (info.inLevelXp / info.needXp);

                    return LevelBadge(
                        level: info.level, progress: progress, size: 64);
                  },
                );
              },
            );
          },
        ),
      ],
    );
  }
}

class FancyProgressBar extends StatefulWidget {
  final double progress;
  final double height;
  final BorderRadiusGeometry borderRadius;
  const FancyProgressBar({
    super.key,
    required this.progress,
    this.height = 8,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
  });
  @override
  State<FancyProgressBar> createState() => _FancyProgressBarState();
}

class _FancyProgressBarState extends State<FancyProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shineCtrl;
  @override
  void initState() {
    super.initState();
    _shineCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2200));
    _loop();
  }

  Future<void> _loop() async {
    while (mounted) {
      await _shineCtrl.forward(from: 0.0);
      await Future.delayed(const Duration(milliseconds: 450));
    }
  }

  @override
  void dispose() {
    _shineCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ClipRRect(
      borderRadius: widget.borderRadius,
      child: LayoutBuilder(
        builder: (context, c) {
          final fullW = c.maxWidth;
          final filledW = (fullW * widget.progress).clamp(0.0, fullW);
          return Stack(
            children: [
              Container(
                  height: widget.height,
                  color: cs.surfaceVariant.withOpacity(0.35)),
              if (filledW > 0)
                Align(
                  alignment: Alignment.centerLeft,
                  child: SizedBox(
                    width: filledW,
                    height: widget.height,
                    child: ClipRect(
                      child: Stack(
                        children: [
                          Positioned.fill(
                              child: Container(
                            decoration: BoxDecoration(
                              color: cs.primary,
                              boxShadow: [
                                BoxShadow(
                                    color:
                                        cs.primary.withOpacity(0.35),
                                    blurRadius: 10)
                              ],
                            ),
                          )),
                          AnimatedBuilder(
                            animation: _shineCtrl,
                            builder: (context, _) {
                              final t = _shineCtrl.value;
                              const edge = 0.08;
                              final tPos =
                                  ((t - edge) / (1 - 2 * edge)).clamp(0.0, 1.0);
                              final eased = Curves.easeInOutCubic
                                  .transform(tPos);
                              final fadeIn =
                                  (t / edge).clamp(0.0, 1.0);
                              final fadeOut =
                                  ((1 - t) / edge).clamp(0.0, 1.0);
                              final visibility =
                                  fadeIn < fadeOut ? fadeIn : fadeOut;
                              final stripeW =
                                  (widget.height * 3).clamp(12.0, 36.0);
                              final travel =
                                  (filledW - stripeW).clamp(0.0, fullW);
                              final left = travel * eased;

                              return Positioned(
                                left: left,
                                top: 0,
                                width: stripeW,
                                height: widget.height,
                                child: IgnorePointer(
                                  child: Opacity(
                                    opacity: 0.8 * visibility,
                                    child: ShaderMask(
                                      blendMode: BlendMode.srcATop,
                                      shaderCallback: (Rect r) =>
                                          const LinearGradient(
                                        begin: Alignment.centerLeft,
                                        end: Alignment.centerRight,
                                        colors: [
                                          Color(0x00FFFFFF),
                                          Color(0x8CFFFFFF),
                                          Color(0x00FFFFFF)
                                        ],
                                        stops: [0.0, 0.5, 1.0],
                                      ).createShader(r),
                                      child:
                                          Container(color: Colors.white),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class LevelBadge extends StatefulWidget {
  final int level;
  final double progress;
  final double size;
  const LevelBadge(
      {super.key, required this.level, required this.progress, this.size = 64});
  @override
  State<LevelBadge> createState() => _LevelBadgeState();
}

class _LevelBadgeState extends State<LevelBadge> with TickerProviderStateMixin {
  late final AnimationController _breathCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat(reverse: true);
  late final Animation<double> _breath =
      CurvedAnimation(parent: _breathCtrl, curve: Curves.easeInOutCubic);

  late final AnimationController _arcCtrl =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 700))
        ..addListener(() =>
            setState(() => _displayProgress = _arcAnim?.value ?? _displayProgress));
  Animation<double>? _arcAnim;

  late double _displayProgress = widget.progress.clamp(0.0, 1.0);
  late int _shownLevel = widget.level;
  bool _animating = false;

  @override
  void didUpdateWidget(covariant LevelBadge old) {
    super.didUpdateWidget(old);
    _animateTo(widget.level, widget.progress.clamp(0.0, 1.0));
  }

  Future<void> _animateTo(int level, double progress) async {
    _arcCtrl.stop();
    _animating = true;

    final goingUp = level > _shownLevel;
    final goingDown = level < _shownLevel;

    if (goingUp) {
      while (_shownLevel < level) {
        await _animateArc(from: _displayProgress, to: 1.0, ms: 280);
        setState(() {
          _shownLevel += 1;
          _displayProgress = 0.0;
        });
        await Future.delayed(const Duration(milliseconds: 50));
      }
      await _animateArc(from: _displayProgress, to: progress, ms: 360);
      _displayProgress = progress;
    } else if (goingDown) {
      while (_shownLevel > level) {
        await _animateArc(from: _displayProgress, to: 0.0, ms: 240);
        setState(() {
          _shownLevel -= 1;
          _displayProgress = 1.0;
        });
        await Future.delayed(const Duration(milliseconds: 40));
      }
      await _animateArc(from: _displayProgress, to: progress, ms: 320);
      _displayProgress = progress;
    } else {
      final delta = (_displayProgress - progress).abs();
      final ms = (180 + 420 * delta).round();
      await _animateArc(from: _displayProgress, to: progress, ms: ms);
      _displayProgress = progress;
    }

    _animating = false;
  }

  Future<void> _animateArc(
      {required double from, required double to, int ms = 700}) async {
    _arcCtrl.stop();
    _arcCtrl.duration = Duration(milliseconds: ms);
    _arcAnim = Tween<double>(begin: from, end: to)
        .chain(CurveTween(curve: Curves.easeInOutCubic))
        .animate(_arcCtrl);
    await _arcCtrl.forward(from: 0.0);
  }

  @override
  void dispose() {
    _breathCtrl.dispose();
    _arcCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          AnimatedBuilder(
            animation: _breath,
            builder: (_, __) {
              final glow = 0.20 + 0.25 * _breath.value;
              return Container(
                width: widget.size,
                height: widget.size,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                        color: cs.primary.withOpacity(glow),
                        blurRadius: 20 + 8 * _breath.value)
                  ],
                ),
              );
            },
          ),
          CustomPaint(
            size: Size.square(widget.size),
            painter: _LevelPainter(
              progress: _displayProgress.clamp(0.0, 1.0),
              trackColor: cs.surfaceVariant.withOpacity(0.45),
              gradientColors: [cs.primary, cs.secondary],
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Lv',
                  style: TextStyle(
                      fontSize: 10,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
              Text('$_shownLevel',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, fontSize: 16)),
            ],
          ),
        ],
      ),
    );
  }
}

class _LevelPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final List<Color> gradientColors;
  _LevelPainter(
      {required this.progress,
      required this.trackColor,
      required this.gradientColors});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.width * 0.10;
    final rect = Offset.zero & size;

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke),
      -math.pi / 2,
      2 * math.pi,
      false,
      trackPaint,
    );

    if (progress > 0) {
      final sweep = (2 * math.pi - 0.0001) * progress;
      final shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: -math.pi / 2 + sweep,
        colors: gradientColors,
      ).createShader(rect);

      final arcPaint = Paint()
        ..shader = shader
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(
        Rect.fromLTWH(stroke / 2, stroke / 2, size.width - stroke, size.height - stroke),
        -math.pi / 2,
        sweep,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _LevelPainter old) =>
      old.progress != progress ||
      old.trackColor != trackColor ||
      old.gradientColors != gradientColors;
}
