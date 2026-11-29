import 'dart:convert';
import 'dart:typed_data';

import 'models.dart';
import 'work.dart';

class TaskAppearance {
  TaskAppearance({this.isProject = false, Uint8List? image})
    : image = image == null
          ? null
          : Uint8List.fromList(image).asUnmodifiableView() {
    if (image != null) validateImage(image);
  }
  static void validateImage(Uint8List bytes) {
    if (bytes.length < 24 || bytes.length > 32768) {
      throw const FormatException('Choose a small JPEG or PNG task image');
    }
    final data = ByteData.sublistView(bytes);
    bool valid(int width, int height) =>
        width > 0 && height > 0 && width <= 256 && height <= 256;
    if (bytes[0] == 137 &&
        bytes[1] == 80 &&
        String.fromCharCodes(bytes.sublist(12, 16)) == 'IHDR') {
      if (valid(data.getUint32(16), data.getUint32(20))) {
        return;
      }
    } else if (bytes[0] == 255 && bytes[1] == 216) {
      var offset = 2;
      while (offset + 9 < bytes.length && bytes[offset] == 255) {
        final marker = bytes[offset + 1];
        if (marker == 255) {
          offset++;
          continue;
        }
        if (marker == 217 || marker == 218) {
          break;
        }
        final length = data.getUint16(offset + 2);
        if (length < 2 || offset + length + 2 > bytes.length) {
          break;
        }
        if ([
          192,
          193,
          194,
          195,
          197,
          198,
          199,
          201,
          202,
          203,
          205,
          206,
          207,
        ].contains(marker)) {
          if (length >= 8 &&
              valid(data.getUint16(offset + 7), data.getUint16(offset + 5))) {
            return;
          }
          break;
        }
        offset += length + 2;
      }
    }
    throw const FormatException(
      'Use a task thumbnail up to 256 pixels and 32 KB',
    );
  }

  final bool isProject;
  final Uint8List? image;
  Map<String, dynamic> toMap() => {
    'isProject': isProject,
    if (image != null) 'image': base64Encode(image!),
  };
  factory TaskAppearance.read(Map<String, dynamic> data) => TaskAppearance(
    isProject: data['isProject'] as bool? ?? false,
    image: data['image'] == null ? null : base64Decode(data['image'] as String),
  );
}

List<Uri> taskLinks(String text) {
  final result = <Uri>[];
  for (final match in RegExp(
    r'''https?://[^\s<>"']+''',
    caseSensitive: false,
  ).allMatches(text)) {
    final uri = Uri.tryParse(
      match.group(0)!.replaceFirst(RegExp(r'[).,;!]+$'), ''),
    );
    if (uri != null &&
        ['http', 'https'].contains(uri.scheme.toLowerCase()) &&
        uri.host.contains('.') &&
        uri.userInfo.isEmpty &&
        uri.toString().length <= 2000 &&
        !result.contains(uri)) {
      result.add(uri);
    }
    if (result.length >= 20) {
      break;
    }
  }
  return result;
}

enum TaskMediaKind { image, video }

class TaskMediaCandidate {
  const TaskMediaCandidate(this.url, this.kind);
  final Uri url;
  final TaskMediaKind kind;
}

abstract interface class TaskMediaRepository {
  Future<List<TaskMediaCandidate>> discover(Uri page);
  Future<Uint8List> thumbnail(TaskMediaCandidate candidate);
  Future<void> open(Uri link);
}

class ProjectEntry {
  const ProjectEntry({
    required this.id,
    required this.title,
    required this.notes,
    required this.appearance,
    this.plan,
    this.task,
  });
  final String id, title, notes;
  final TaskAppearance appearance;
  final TaskPlan? plan;
  final OrchardTask? task;
}

List<ProjectEntry> projectEntries(
  String orchard,
  List<TaskPlan> plans,
  List<OrchardTask> tasks,
  Map<String, TaskAppearance> appearances,
) {
  final lookup = TaskPlanLookup(plans);
  final result = <ProjectEntry>[];
  final seen = <String>{};
  for (final plan in plans.where(
    (p) => p.propertyId == orchard && !p.deleted,
  )) {
    final appearance = appearances[plan.id];
    if (appearance?.isProject == true) {
      result.add(
        ProjectEntry(
          id: plan.id,
          title: plan.title,
          notes: plan.notes,
          appearance: appearance!,
          plan: plan,
        ),
      );
      seen.add(plan.id);
    }
  }
  for (final task in tasks.where(
    (t) =>
        t.propertyId == orchard &&
        !t.membershipExcluded &&
        t.status != TaskStatus.deleted &&
        !(lookup.forTask(t)?.deleted ?? false),
  )) {
    if (lookup.forTask(task) != null) {
      continue;
    }
    final id = task.groupId ?? task.id;
    final appearance = appearances[id];
    if (appearance?.isProject == true && seen.add(id)) {
      result.add(
        ProjectEntry(
          id: id,
          title: task.title,
          notes: task.notes,
          appearance: appearance!,
          task: task,
        ),
      );
    }
  }
  result.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  return result;
}

/// Completion follows current checklist membership, not an extra stored flag.
/// A new repeating occurrence becomes active even before materialization runs.
bool projectCompleted(
  ProjectEntry entry,
  List<OrchardTask> tasks,
  DateTime now,
) {
  final plan = entry.plan;
  final List<OrchardTask> members;
  if (plan != null) {
    final key = taskOccurrences(plan, now).lastOrNull?.key;
    members = tasks
        .where(
          (t) => belongsToTaskPlan(t, plan) && taskCycleKey(t, plan) == key,
        )
        .toList();
  } else if (entry.task?.groupId != null) {
    members = tasks
        .where(
          (t) =>
              t.propertyId == entry.task!.propertyId && t.groupId == entry.id,
        )
        .toList();
  } else {
    members = [if (entry.task != null) entry.task!];
  }
  final visible = members
      .where((t) => !t.membershipExcluded && t.status != TaskStatus.deleted)
      .toList();
  return visible.isNotEmpty &&
      visible.every((t) => t.status == TaskStatus.completed);
}
