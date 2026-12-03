import 'package:studybuddy/core/services/reminders/reminder_plan.dart';
import 'package:studybuddy/core/services/reminders/reminder_service.dart';

/// Stands in for the phone's notification centre.
class FakeReminderService implements ReminderService {
  @override
  bool supported;

  /// What the system currently allows; a prompt flips it to [willGrant].
  bool allowed;
  bool willGrant;

  int prompts = 0;
  int cancels = 0;
  final List<List<ReminderPlan>> replaced = [];

  FakeReminderService({
    this.supported = true,
    this.allowed = false,
    this.willGrant = true,
  });

  List<ReminderPlan> get queued => replaced.isEmpty ? const [] : replaced.last;

  @override
  Future<bool> hasPermission() async => allowed;

  @override
  Future<bool> requestPermission() async {
    prompts++;
    allowed = allowed || willGrant;
    return allowed;
  }

  @override
  Future<void> replaceAll(List<ReminderPlan> plans) async =>
      replaced.add(List.of(plans));

  @override
  Future<void> cancelAll() async {
    cancels++;
    replaced.add(const []);
  }
}
