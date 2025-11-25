import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

const bool kUseOrderByArchivedAt = false;

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser!.uid;

    final historyRoot = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('history');

    final tasksRef = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('tasks');

    return HistoryTab(historyRoot: historyRoot, tasksRef: tasksRef);
  }
}

class HistoryTab extends StatelessWidget {
  final CollectionReference<Map<String, dynamic>> historyRoot;
  final CollectionReference<Map<String, dynamic>> tasksRef;

  const HistoryTab({
    super.key,
    required this.historyRoot,
    required this.tasksRef,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    debugPrint('HISTORY ROOT PATH => ${historyRoot.path}');
    debugPrint('TODAY TASKS PATH  => ${tasksRef.path}');

    return Column(
      children: [
        Expanded(
          child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: historyRoot.snapshots(),
            builder: (context, daysSnap) {
              if (daysSnap.hasData) {
                debugPrint(
                  'RAW HISTORY DAYS => ${daysSnap.data!.docs.map((d) => d.id).toList()}',
                );
              }

              if (daysSnap.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              if (daysSnap.hasError) {
                final err = daysSnap.error.toString();
                debugPrint('History load error: $err');
                return _ErrorBox('Couldn’t load history:\n$err');
              }

              final days = [
                ...(daysSnap.data?.docs ??
                    const <QueryDocumentSnapshot<Map<String, dynamic>>>[])
              ];
              days.sort((a, b) => b.id.compareTo(a.id));

              if (days.isEmpty) {
                return _EmptyHistory(cs: cs, hintPath: historyRoot.path);
              }

              return ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: days.length,
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemBuilder: (context, i) {
                  final dayDoc = days[i];
                  final ymd = dayDoc.id;
                  final dayTasksRef = dayDoc.reference.collection('tasks');

                  return Card(
                    color: cs.surfaceVariant,
                    elevation: 1,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      title: Text(
                        ymd,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      subtitle: _DaySummary(tasksRef: dayTasksRef),
                      children: [
                        const Divider(height: 1),
                        _DayTaskList(tasksRef: dayTasksRef),
                        const SizedBox(height: 8),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ErrorBox extends StatelessWidget {
  final String message;
  const _ErrorBox(this.message);

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    );
  }
}

class _EmptyHistory extends StatelessWidget {
  final ColorScheme cs;
  final String hintPath;
  const _EmptyHistory({required this.cs, this.hintPath = ''});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.history, size: 40, color: cs.onSurfaceVariant),
            const SizedBox(height: 8),
            Text('No quests logged yet.', style: TextStyle(color: cs.onSurface)),
            const SizedBox(height: 4),
            Text(
              'Completed quests will appear here at the end of the day.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _DaySummary extends StatelessWidget {
  final CollectionReference<Map<String, dynamic>> tasksRef;
  const _DaySummary({required this.tasksRef});

  double _xpForTask(Map<String, dynamic> t) {
    const factor = {'A': 5.0, 'B': 3.0, 'C': 2.0, 'D': 1.0};
    final diff = (t['difficulty'] as String?) ?? 'C';
    final f = factor[diff] ?? 2.0;
    final hrs =
        ((t['durationHours'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 12.0);
    return hrs * f;
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: tasksRef.snapshots(),
      builder: (context, snap) {
        if (snap.hasError || !snap.hasData) return const SizedBox.shrink();
        final docs = snap.data!.docs;
        final xp =
            docs.fold<double>(0.0, (sum, d) => sum + _xpForTask(d.data()));
        return Text('Completed: ${docs.length} • XP: ${xp.toStringAsFixed(1)}');
      },
    );
  }
}

class _DayTaskList extends StatelessWidget {
  final CollectionReference<Map<String, dynamic>> tasksRef;
  const _DayTaskList({required this.tasksRef});

  @override
  Widget build(BuildContext context) {
    final stream = kUseOrderByArchivedAt
        ? tasksRef.orderBy('archivedAt', descending: true).snapshots()
        : tasksRef.snapshots();

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: stream,
      builder: (context, snap) {
        if (snap.hasError) {
          return Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              'Couldn’t load tasks:\n${snap.error}',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          );
        }
        if (!snap.hasData) return const SizedBox.shrink();

        final docs = snap.data!.docs;
        if (docs.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text('No tasks recorded this day.'),
            ),
          );
        }

        return ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: docs.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (_, i) {
            final m = docs[i].data();
            final title = (m['title'] ?? '') as String;
            final desc = (m['description'] ?? '') as String;
            final diff = (m['difficulty'] ?? '-') as String;
            final hrs = (m['durationHours'] ?? '-') as Object;

            return ListTile(
              dense: true,
              leading: const Icon(Icons.check_circle),
              title: Text(title.isEmpty ? '(untitled)' : title),
              subtitle: Text(
                'Difficulty $diff • ${hrs}h\n$desc',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            );
          },
        );
      },
    );
  }
}
