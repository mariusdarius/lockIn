import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'dart:math' as math;

import '../rating.dart';

class DashboardTab extends StatefulWidget {
  final CollectionReference<Map<String, dynamic>> tasksRef;
  final DocumentReference<Map<String, dynamic>> userRef;

  const DashboardTab({
    super.key,
    required this.tasksRef,
    required this.userRef,
  });

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  late final String _greeting;

  static const Map<String, double> _xpFactor = {
    'A': 5.0, 'B': 3.0, 'C': 2.0, 'D': 1.0,
  };
  static const double _capHoursPerTask = 12.0;

  double _xpForTask(Map<String, dynamic> t) {
    final diff = (t['difficulty'] as String?) ?? 'C';
    final factor = _xpFactor[diff] ?? 2.0;
    final hoursRaw = (t['durationHours'] as num?)?.toDouble() ?? 0.0;
    final hours = hoursRaw.clamp(0.0, _capHoursPerTask);
    return hours * factor;
  }

  String _todayStr() {
    final now = DateTime.now();
    final d = DateTime(now.year, now.month, now.day);
    final mm = d.month.toString().padLeft(2, '0');
    final dd = d.day.toString().padLeft(2, '0');
    return "${d.year}-$mm-$dd";
  }

  @override
  void initState() {
    super.initState();
    _greeting = _randomGreeting();
  }

  void _goToAddTab() => DefaultTabController.of(context).animateTo(1);

  String _randomGreeting() {
    final hour = DateTime.now().hour;
    final timePrefix =
        hour < 12 ? 'Good morning!' : hour < 18 ? 'Good afternoon!' : 'Good evening!';
    final messages = [
      "Ready to add a new quest? 🗡️",
      "Your quests await your return. 📜",
      "Let’s make progress on your journey today! ⚔️",
      "You’ve got this! One step at a time! 🧭",
      "Another day, another win! 🏅",
      "Focus mode: ON 🔥",
      "Adventure calls. 🌄",
      "Ready to conquer new goals? 🎯",
      "Small steps make big results! ✨",
      "Let’s make today productive! ✨",
      "Let’s level up! 💫",
    ];
    final rnd = math.Random();
    final msg = messages[rnd.nextInt(messages.length)];
    return "$timePrefix $msg";
  }

  Future<void> _toggleDoneReversible({
    required DocumentReference<Map<String, dynamic>> taskRef,
    required bool newDone,
  }) async {
    final today = _todayStr();
    await taskRef.set({
      'done': newDone,
      'updatedAt': FieldValue.serverTimestamp(),
      'rewardedLifetime': false,
      'rewardedOn': newDone ? today : null,
    }, SetOptions(merge: true));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            color: cs.surfaceVariant,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Daily Quest Board',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(_greeting),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: widget.tasksRef.orderBy('updatedAt', descending: true).snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = snap.data!.docs;
                if (docs.isEmpty) {
                  return const Center(child: Text('No quests yet — add one!'));
                }

                return ListView.separated(
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) {
                    final d = docs[i];
                    final t = d.data();
                    final done = (t['done'] as bool?) ?? false;

                    final cardColor =
                        done ? const Color(0xFF4E9F70) : const Color(0xFFB85C5C);
                    final textColor = Colors.white;

                    return Card(
                      color: cardColor,
                      elevation: 2,
                      shadowColor: Colors.black26,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ListTile(
                        onTap: () {
                          showDialog<void>(
                            context: context,
                            builder: (ctx) {
                              final title = (t['title'] ?? '') as String;
                              final desc = (t['description'] ?? '') as String;
                              final diff = (t['difficulty'] ?? '-') as String;
                              final hrs = (t['durationHours'] ?? '-') as Object;

                              return AlertDialog(
                                title: Text(title.isEmpty ? 'Quest details' : title),
                                content: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Duration: ${hrs}h'),
                                    Text('Difficulty: $diff'),
                                    const SizedBox(height: 12),
                                    Text(
                                      desc.isEmpty ? '(No additional details)' : desc,
                                    ),
                                  ],
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.of(ctx).pop(),
                                    child: const Text('Close'),
                                  ),
                                ],
                              );
                            },
                          );
                        },
                        leading: Checkbox(
                          value: done,
                          activeColor: Colors.white,
                          checkColor: done
                              ? const Color(0xFF2C6B4F)
                              : const Color(0xFF7B3B3B),
                          onChanged: (v) async {
                            final newDone = v ?? false;

                            try {
                              await _toggleDoneReversible(
                                taskRef: d.reference,
                                newDone: newDone,
                              );

                              final xp = _xpForTask(t);
                              final rating = await RatingService.instance();

                              if (newDone) {
                                await rating.addFromXp(xp);
                                await d.reference.update({
                                  'rewardedXp': xp,
                                  'rewardedOn': _todayStr(),
                                  'rewardedRp': true,
                                });
                              } else {
                                final awardedOn =
                                    (t['rewardedOn'] as String?) ?? _todayStr();
                                await rating.removeFromXp(
                                  xp,
                                  awardedOnYmd: awardedOn,
                                );
                                await d.reference.update({
                                  'rewardedXp': null,
                                  'rewardedOn': null,
                                  'rewardedRp': false,
                                });
                              }
                            } catch (e) {
                              if (!mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('Update failed: $e')),
                              );
                            }
                          },
                        ),
                        title: Text(
                          t['title'] ?? '',
                          style: TextStyle(
                            color: textColor,
                            fontWeight: FontWeight.bold,
                            decoration:
                                done ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        subtitle: Text(
                          '${t['durationHours'] ?? '-'}h • Difficulty ${t['difficulty'] ?? '-'}\n${t['description'] ?? ''}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: textColor.withOpacity(0.9)),
                        ),
                        trailing: IconButton(
                          tooltip: 'Delete',
                          icon: const Icon(Icons.delete, color: Colors.white),
                          onPressed: () async {
                            final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    title: const Text('Delete quest?'),
                                    content: Text(
                                      '“${t['title'] ?? 'Quest'}” will be removed.',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, false),
                                        child: const Text('Cancel'),
                                      ),
                                      FilledButton(
                                        onPressed: () =>
                                            Navigator.pop(ctx, true),
                                        child: const Text('Delete'),
                                      ),
                                    ],
                                  ),
                                ) ??
                                false;

                            if (!confirm) return;

                            final backup =
                                Map<String, dynamic>.from(t);
                            await d.reference.delete();

                            if (!mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Deleted “${t['title'] ?? 'Task'}”.',
                                ),
                                action: SnackBarAction(
                                  label: 'UNDO',
                                  onPressed: () {
                                    d.reference.set({
                                      ...backup,
                                      'updatedAt': FieldValue.serverTimestamp(),
                                    });
                                  },
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),

          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _goToAddTab,
              icon: const Icon(Icons.add),
              label: const Text('Add Quest'),
            ),
          ),
        ],
      ),
    );
  }
}
