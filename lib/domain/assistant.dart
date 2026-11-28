import 'models.dart';
import 'work.dart';

/// Provider boundary: other services can implement this without UI changes.
enum AiProvider { openai }

class AiSettings {
  const AiSettings({
    this.provider = AiProvider.openai,
    this.model = 'gpt-4.1-mini',
    this.apiKey = '',
  });
  final AiProvider provider;
  final String model, apiKey;
  bool get configured => apiKey.trim().isNotEmpty;
}

abstract interface class AssistantSettingsStore {
  Future<AiSettings> load(String userId);
  Future<void> save(String userId, AiSettings settings);
  Future<void> clear(String userId);
}

abstract interface class OrchardAssistant {
  Future<AssistantReply> ask(
    AiSettings settings,
    String question,
    Map<String, Object?> context,
  );
}

/// Suggestions cannot write records; only the ordinary task form can save them.
class TaskDraft {
  TaskDraft({
    required String title,
    this.notes = '',
    this.startDate,
    this.endDate,
    this.repeat = RepeatSchedule.none,
    this.taxonId,
    this.eventType,
    this.sourceId,
  }) : title = requiredText(title, 'Task title') {
    if (title.length > 500 || notes.length > 10000) {
      throw const FormatException('Task suggestion is too long');
    }
    if (startDate != null) parseCalendarDate(startDate!);
    validateTaskDates(startDate, endDate);
    if (repeat != RepeatSchedule.none && startDate == null) {
      throw const FormatException('Repeating task needs a start date');
    }
  }
  final String title, notes;
  final String? startDate, endDate, taxonId, sourceId;
  final RepeatSchedule repeat;
  final ActivityType? eventType;
  factory TaskDraft.fromJson(
    Map<String, dynamic> json,
    Set<String> allowedTaxa,
  ) {
    final taxon = json['taxonId'] as String?;
    if (taxon != null && !allowedTaxa.contains(taxon)) {
      throw const FormatException('Unknown plant classification in suggestion');
    }
    final event = json['eventType'] as String?;
    if (event == 'harvest' || event == 'photo') {
      throw const FormatException(
        'Record harvest quantities and photos directly in the app',
      );
    }
    return TaskDraft(
      title: json['title'] as String,
      notes: json['notes'] as String,
      startDate: json['startDate'] as String?,
      endDate: json['endDate'] as String?,
      repeat: RepeatSchedule.values.byName(json['repeat'] as String),
      taxonId: taxon,
      eventType: event == null ? null : ActivityType.values.byName(event),
    );
  }
}

class AssistantReply {
  AssistantReply(this.message, this.tasks);
  final String message;
  final List<TaskDraft> tasks;
  factory AssistantReply.fromJson(
    Map<String, dynamic> json,
    Set<String> allowedTaxa,
  ) {
    final message = json['message'] as String;
    final tasks = json['tasks'] as List;
    if (message.length > 20000 || tasks.length > 5) {
      throw const FormatException('Assistant response exceeds limits');
    }
    return AssistantReply(
      message,
      tasks
          .map(
            (t) => TaskDraft.fromJson(
              Map<String, dynamic>.from(t as Map),
              allowedTaxa,
            ),
          )
          .toList(),
    );
  }
}

class SharedResource {
  const SharedResource({
    required this.id,
    required this.url,
    required this.text,
  });
  final String id, url, text;
  static SharedResource? fromText(String id, String text) {
    if (text.length > 10000) {
      return null;
    }
    for (final match in RegExp(
      r'''https?://[^\s<>"']+''',
      caseSensitive: false,
    ).allMatches(text)) {
      final value = match.group(0)!.replaceFirst(RegExp(r'[).,;!]+$'), '');
      final uri = Uri.tryParse(value);
      if (value.length <= 2000 &&
          uri != null &&
          uri.host.isNotEmpty &&
          uri.userInfo.isEmpty &&
          uri.host.contains('.')) {
        return SharedResource(id: id, url: uri.toString(), text: text);
      }
    }
    return null;
  }

  TaskDraft get taskDraft => TaskDraft(
    title: 'Review shared orchard idea',
    notes:
        '${text.length > 7000 ? text.substring(0, 7000) : text}\n\nSource: $url',
    sourceId: id,
  );
}

abstract interface class SharedResourceInbox {
  Future<List<SharedResource>> read();
  Future<void> add(String text);
  Future<void> dismiss(String id);
}
