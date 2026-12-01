/// Daily task planning over the `reminders` table (pure, unit-tested).
/// Recurring tasks (cleaning / disinfection / weighing …) store their period
/// as ref_table = 'repeat_days', ref_id = N.
library tasks;

enum TaskBucket { overdue, today, upcoming, later }

DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);

TaskBucket bucketFor(DateTime due, DateTime now, {int upcomingDays = 7}) {
  final d = _day(due), t = _day(now);
  if (d.isBefore(t)) return TaskBucket.overdue;
  if (d == t) return TaskBucket.today;
  if (!d.isAfter(DateTime(t.year, t.month, t.day + upcomingDays))) return TaskBucket.upcoming;
  return TaskBucket.later;
}

/// Groups open tasks (rows with a 'due' ISO date), each bucket sorted by date.
Map<TaskBucket, List<Map<String, Object?>>> groupTasks(List<Map<String, Object?>> rows, DateTime now,
    {int upcomingDays = 7}) {
  final out = {for (final b in TaskBucket.values) b: <Map<String, Object?>>[]};
  for (final r in rows) {
    final due = DateTime.tryParse('${r['due']}');
    if (due == null) continue;
    out[bucketFor(due, now, upcomingDays: upcomingDays)]!.add(r);
  }
  for (final l in out.values) {
    l.sort((a, b) => '${a['due']}'.compareTo('${b['due']}'));
  }
  return out;
}

int? repeatDays(Map<String, Object?> r) =>
    r['ref_table'] == 'repeat_days' && r['ref_id'] is int && (r['ref_id'] as int) > 0 ? r['ref_id'] as int : null;

/// Next occurrence of a recurring task completed on [completedOn]: counted from
/// the later of the due date and the completion day, so late completion does
/// not create a backlog of past-due copies.
DateTime nextOccurrence(DateTime due, DateTime completedOn, int everyDays) {
  final base = _day(completedOn).isAfter(_day(due)) ? _day(completedOn) : _day(due);
  return DateTime(base.year, base.month, base.day + everyDays);
}
