import '../preferences/ai_preferences.dart';
import 'ai_task_detector.dart';

/// Picks the sampling temperature for a task.
///
/// Temperature only controls randomness, not how well the model reasons, so
/// precise tasks stay low and the creativity preference can only move the
/// value inside a safe range for that task.
class AiTemperatureStrategy {
  const AiTemperatureStrategy();

  static const base = <AiTask, double>{
    AiTask.translation: 0.15,
    AiTask.problemSolving: 0.15,
    AiTask.summarization: 0.25,
    AiTask.research: 0.30,
    AiTask.rewriting: 0.55,
    AiTask.explanation: 0.35,
    AiTask.general: 0.45,
  };

  /// Highest value each task may reach, whatever the preference says.
  static const ceiling = <AiTask, double>{
    AiTask.translation: 0.35,
    AiTask.problemSolving: 0.35,
    AiTask.summarization: 0.5,
    AiTask.research: 0.55,
    AiTask.rewriting: 0.9,
    AiTask.explanation: 0.7,
    AiTask.general: 1.0,
  };

  /// Each creativity step away from the middle moves the value this much.
  static const step = 0.08;

  /// The value to send, or null when the user turned temperature off for a
  /// provider that rejects it.
  double? temperature(AiTask task, AiPreferences prefs) {
    if (!prefs.sendTemperature) return null;
    final shifted =
        (base[task] ?? 0.45) + (prefs.creativity - 3) * step;
    final top = ceiling[task] ?? 1.0;
    final value = shifted.clamp(0.0, top);
    return double.parse(value.toStringAsFixed(2));
  }
}
