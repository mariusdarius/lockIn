import 'dart:math' as math;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

const double kDailyDecayFactor = 0.9;
const int kRpPerXp = 10;

String titleFor(double rs) {
  if (rs >= 5000) return "Productivity Deity";

  if (rs >= 4000) return "God of Getting Things Done";

  if (rs >= 3500) return "Workflow Wizard";

  if (rs >= 3000) return "Supreme Scheduler";

  if (rs >= 2500) return "Master of Multitasking";

  if (rs >= 2000) return "Deadline Destroyer";

  if (rs >= 1500) return "Habit Hero";

  if (rs >= 1000) return "Consistent Climber";

  if (rs >= 300)  return "Part-Time Adventurer";

  if (rs >= 100)  return "Rookie";

  if (rs >= 50) return "Sleeping Adventurer";

  return "Professional Procrastinator";

}

String todayStr() {
  final now = DateTime.now();
  final d = DateTime(now.year, now.month, now.day);
  final mm = d.month.toString().padLeft(2, '0');
  final dd = d.day.toString().padLeft(2, '0');
  return "${d.year}-$mm-$dd";
}

int _daysBetween(String from, String to) {
  DateTime parse(String s) {
    final p = s.split('-').map(int.parse).toList(growable: false);
    return DateTime(p[0], p[1], p[2]); // lokal 00:00
  }
  return parse(to).difference(parse(from)).inDays;
}

class RatingService {
  final FirebaseFirestore _db;
  final String _uid;
  late final DocumentReference<Map<String, dynamic>> _doc;

  RatingService._(this._db, this._uid) {
    _doc = _db.collection('users').doc(_uid).collection('meta').doc('rating');
  }

  static Future<RatingService> instance() async {
    final uid = FirebaseAuth.instance.currentUser!.uid;
    final svc = RatingService._(FirebaseFirestore.instance, uid);
    await svc._ensureDoc();
    return svc;
  }

  Future<void> _ensureDoc() async {
    final snap = await _doc.get();
    if (!snap.exists) {
      await _doc.set({
        'rating': 100.0,            
        'lastDecayDate': todayStr(),
      }, SetOptions(merge: true));
    }
  }

  Stream<({double rating, String title})> watch() {
    return _doc.snapshots().map((s) {
      final m = s.data() ?? {};
      final r = (m['rating'] as num?)?.toDouble() ?? 0.0;
      return (rating: r, title: titleFor(r));
    });
  }

  Future<void> touchDecay() async {
    final today = todayStr();
    await _db.runTransaction((tx) async {
      final snap = await tx.get(_doc);
      final m = snap.data() ?? {};
      final rating = (m['rating'] as num?)?.toDouble() ?? 0.0;
      final last = (m['lastDecayDate'] as String?) ?? today;

      final days = _daysBetween(last, today);
      if (days <= 0) {
        tx.set(_doc, {'lastDecayDate': today}, SetOptions(merge: true));
        return;
      }

      final factor = math.pow(kDailyDecayFactor, days).toDouble();
      final decayed = rating * factor;
      tx.set(_doc, {
        'rating': decayed,
        'lastDecayDate': today,
      }, SetOptions(merge: true));
    });
  }

  Future<void> addFromXp(double xp) async {
    final rp = (xp * kRpPerXp).round();
    await _db.runTransaction((tx) async {
      final snap = await tx.get(_doc);
      final m = snap.data() ?? {};
      final rating = (m['rating'] as num?)?.toDouble() ?? 0.0;
      final last = (m['lastDecayDate'] as String?) ?? todayStr();

      final today = todayStr();
      final days = _daysBetween(last, today);
      final base = days > 0
          ? rating * math.pow(kDailyDecayFactor, days).toDouble()
          : rating;

      tx.set(_doc, {
        'rating': base + rp,
        'lastDecayDate': today,
      }, SetOptions(merge: true));
    });
  }

  Future<void> removeFromXp(double xp, {required String awardedOnYmd}) async {
    final today = todayStr();
    final daysSinceAward = _daysBetween(awardedOnYmd, today).clamp(0, 100000);

    final rpOriginal = (xp * kRpPerXp).roundToDouble();
    final decayFactor = math.pow(kDailyDecayFactor, daysSinceAward).toDouble();
    final rpTodayValue = (rpOriginal * decayFactor).round();

    await _db.runTransaction((tx) async {
      final snap = await tx.get(_doc);
      final m = snap.data() ?? {};
      final rating = (m['rating'] as num?)?.toDouble() ?? 0.0;
      final last = (m['lastDecayDate'] as String?) ?? today;

      final daysToToday = _daysBetween(last, today);
      final factor = daysToToday > 0
          ? math.pow(kDailyDecayFactor, daysToToday).toDouble()
          : 1.0;
      final base = rating * factor;

      final newRating = (base - rpTodayValue).clamp(0.0, double.infinity);
      tx.set(_doc, {
        'rating': newRating,
        'lastDecayDate': today,
      }, SetOptions(merge: true));
    });
  }
}
