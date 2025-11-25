import 'package:cloud_firestore/cloud_firestore.dart';

String _ymdNowLocal() {
  final now = DateTime.now();
  final d = DateTime(now.year, now.month, now.day);
  final mm = d.month.toString().padLeft(2, '0');
  final dd = d.day.toString().padLeft(2, '0');
  return '${d.year}-$mm-$dd';
}

/// Moves all DONE tasks from `tasksRef` to today's history:
/// users/{uid}/history/{yyyy-MM-dd}/tasks/{taskId}
/// Ensures the parent day doc exists, adds `archivedAt`, then deletes the task.
Future<void> archiveCompletedTasksNow({
  required CollectionReference<Map<String, dynamic>> tasksRef,
  required CollectionReference<Map<String, dynamic>> historyRoot,
}) async {
  final ymd = _ymdNowLocal();
  final dayDocRef = historyRoot.doc(ymd);
  final dayTasks = dayDocRef.collection('tasks');

  final snap = await tasksRef.where('done', isEqualTo: true).get();
  if (snap.docs.isEmpty) return;

  final batch = tasksRef.firestore.batch();

  // 🔑 make sure the parent *day doc* exists so it shows up in queries
  batch.set(
    dayDocRef,
    {
      'day': ymd,
      'createdAt': FieldValue.serverTimestamp(),
    },
    SetOptions(merge: true),
  );

  for (final d in snap.docs) {
    final data = Map<String, dynamic>.from(d.data());

    // mark when it was archived (your day list orders by this)
    data['archivedAt'] = FieldValue.serverTimestamp();

    batch.set(dayTasks.doc(d.id), data, SetOptions(merge: true));
    batch.delete(d.reference);
  }

  await batch.commit();
}

/// Creates a visible day with a couple of sample tasks for UI testing.
Future<void> seedSampleHistoryDay({
  required CollectionReference<Map<String, dynamic>> historyRoot,
}) async {
  final ymd = _ymdNowLocal();
  final dayDocRef = historyRoot.doc(ymd);
  final dayTasks = dayDocRef.collection('tasks');

  final batch = historyRoot.firestore.batch();

  // ensure the day doc exists (otherwise UI won't list this date)
  batch.set(
    dayDocRef,
    {
      'day': ymd,
      'createdAt': FieldValue.serverTimestamp(),
    },
    SetOptions(merge: true),
  );

  batch.set(dayTasks.doc('sample-1'), {
    'title': 'Read 30 mins',
    'description': 'Atomic Habits, Chapter 3',
    'difficulty': 'D',
    'durationHours': 0.5,
    'archivedAt': FieldValue.serverTimestamp(),
    'done': true,
  });

  batch.set(dayTasks.doc('sample-2'), {
    'title': 'Gym',
    'description': 'Push day',
    'difficulty': 'B',
    'durationHours': 1.0,
    'archivedAt': FieldValue.serverTimestamp(),
    'done': true,
  });

  await batch.commit();
}
