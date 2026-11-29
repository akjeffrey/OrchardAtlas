import '../domain/task_projects.dart';

import 'dart:async';

import '../domain/extensions.dart';
import '../domain/seed_trays.dart';
import 'seed_tray_mapping.dart';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';

import '../domain/work.dart';
import 'work_mapping.dart';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../domain/models.dart';
import '../domain/map_icons.dart';
import 'icon_mapping.dart';
import '../domain/orchards.dart';
import '../domain/landscape.dart';
import 'landscape_mapping.dart';
import '../domain/repositories.dart';
import 'firestore_mapping.dart';

class FirestoreOrchardRepository
    implements
        OrchardRepository,
        OrchardDirectoryRepository,
        OrchardRecords,
        SeedTrayRepository {
  FirestoreOrchardRepository(
    this.firestore,
    this.preferences, {
    this.storage,
    this.currentUserId,
  });
  final FirebaseStorage? storage;
  final String Function()? currentUserId;
  final FirebaseFirestore firestore;
  final SharedPreferences preferences;
  final _pendingPlaces = <String, Place>{};
  final _failures = StreamController<WriteFailure>.broadcast();
  @override
  Stream<WriteFailure> get writeFailures => _failures.stream;
  CollectionReference<Map<String, dynamic>> _items(String propertyId) =>
      firestore.collection('properties').doc(propertyId).collection('items');

  void _observe(String id, Future<void> acknowledgement) {
    unawaited(
      acknowledgement.catchError((Object error) {
        final code = error is FirebaseException ? error.code : 'write-failed';
        _failures.add(
          WriteFailure(
            id,
            'Sync rejected ($code). This record may have been rolled back. Restore access and enter it again.',
          ),
        );
      }),
    );
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> _cachedProperty(
    DocumentReference<Map<String, dynamic>> reference,
  ) async {
    try {
      final cached = await reference.get(
        const GetOptions(source: Source.cache),
      );
      if (cached.exists) return cached;
    } on FirebaseException catch (error) {
      // A cache miss needs the server. Other errors must remain visible.
      if (error.code != 'unavailable') rethrow;
    }
    return reference.get(const GetOptions(source: Source.server));
  }

  Future<void> _checkAccess(Place place, String userId) async {
    if (place.ownerId == userId) return;
    final membership = await firestore
        .collection('properties')
        .doc(place.id)
        .collection('members')
        .doc(userId)
        .get();
    if (!membership.exists ||
        !['editor', 'viewer'].contains(membership.data()?['role'])) {
      throw StateError('Orchard access unavailable');
    }
  }

  @override
  Future<Place> openDefaultPlace(String userId) async {
    final key = 'default-place:$userId';
    final knownId = preferences.getString(key);
    if (knownId != null) {
      final pending = _pendingPlaces[knownId];
      if (pending != null && pending.ownerId == userId) return pending;
      final reference = firestore.collection('properties').doc(knownId);
      final doc = await _cachedProperty(reference);
      if (!doc.exists) {
        throw StateError('Property unavailable. Reconnect to restore access.');
      }
      final place = FirestoreMapping.placeFromMap(doc.id, doc.data()!);
      await _checkAccess(place, userId);
      return place;
    }
    // Server lookup prevents a cache miss from creating duplicate default places.
    final existing = await firestore
        .collection('properties')
        .where('ownerId', isEqualTo: userId)
        .get(const GetOptions(source: Source.server));
    final docs = existing.docs.toList()..sort((a, b) => a.id.compareTo(b.id));
    final Place place;
    if (docs.isNotEmpty) {
      place = FirestoreMapping.placeFromMap(docs.first.id, docs.first.data());
    } else {
      place = Place(
        id: const Uuid().v4(),
        name: 'Home Orchard',
        ownerId: userId,
        createdAt: DateTime.now().toUtc(),
      );
      _observe(
        place.id,
        firestore
            .collection('properties')
            .doc(place.id)
            .set(FirestoreMapping.placeToMap(place)),
      );
    }
    await preferences.setString(key, place.id);
    return place;
  }

  @override
  Stream<List<Place>> watchPlaces(String userId) => Stream.multi((controller) {
    final owned = <String, Place>{}, shared = <String, Place>{};
    void emit() => controller.add(
      {...owned, ...shared}.values.toList()
        ..sort((a, b) => a.name.compareTo(b.name)),
    );
    final a = firestore
        .collection('properties')
        .where('ownerId', isEqualTo: userId)
        .snapshots()
        .listen((s) {
          owned
            ..clear()
            ..addAll({
              for (final d in s.docs)
                d.id: FirestoreMapping.placeFromMap(d.id, d.data()),
            });
          emit();
        }, onError: controller.addError);
    final b = firestore
        .collection('users')
        .doc(userId)
        .collection('orchards')
        .snapshots()
        .listen((s) async {
          try {
            final places = <String, Place>{};
            for (final link in s.docs) {
              try {
                final d = await firestore
                    .collection('properties')
                    .doc(link.id)
                    .get();
                if (d.exists) {
                  places[d.id] = FirestoreMapping.placeFromMap(d.id, d.data()!);
                }
              } on FirebaseException catch (e) {
                if (e.code != 'permission-denied') rethrow;
              }
            }
            shared
              ..clear()
              ..addAll(places);
            emit();
          } catch (e, st) {
            controller.addError(e, st);
          }
        }, onError: controller.addError);
    controller.onCancel = () async {
      await a.cancel();
      await b.cancel();
    };
  });
  @override
  Future<Place> createPlace(String userId, String name) async {
    final place = Place(
      id: const Uuid().v4(),
      name: requiredText(name, 'Orchard name'),
      ownerId: userId,
      createdAt: DateTime.now().toUtc(),
    );
    _pendingPlaces[place.id] = place;
    _observe(
      place.id,
      firestore
          .collection('properties')
          .doc(place.id)
          .set(FirestoreMapping.placeToMap(place))
          .whenComplete(() => _pendingPlaces.remove(place.id)),
    );
    return place;
  }

  @override
  Future<Place> renamePlace(String userId, String placeId, String name) async {
    final doc = await _cachedProperty(
      firestore.collection('properties').doc(placeId),
    );
    final old = FirestoreMapping.placeFromMap(doc.id, doc.data()!);
    if (old.ownerId != userId) {
      throw StateError('Orchard belongs to another user');
    }
    final renamed = Place(
      id: old.id,
      name: name,
      ownerId: old.ownerId,
      createdAt: old.createdAt,
    );
    _observe(placeId, doc.reference.update({'name': renamed.name}));
    return renamed;
  }

  @override
  Future<void> selectPlace(String userId, String placeId) async {
    final pending = _pendingPlaces[placeId];
    final place =
        pending ??
        await () async {
          final doc = await _cachedProperty(
            firestore.collection('properties').doc(placeId),
          );
          if (!doc.exists) throw StateError('Orchard unavailable');
          return FirestoreMapping.placeFromMap(doc.id, doc.data()!);
        }();

    await _checkAccess(place, userId);
    if (!await preferences.setString('default-place:$userId', place.id)) {
      throw StateError('Could not save orchard selection');
    }
  }

  @override
  Stream<RepositorySnapshot<List<ManagedPlant>>> watchPlants(
    String propertyId,
  ) => _items(propertyId).snapshots(includeMetadataChanges: true).map((s) {
    final plants =
        s.docs
            .map(
              (d) => FirestoreMapping.plantFromMap(propertyId, d.id, d.data()),
            )
            .toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return RepositorySnapshot(
      plants,
      isFromCache: s.metadata.isFromCache,
      hasPendingWrites: s.metadata.hasPendingWrites,
    );
  });
  @override
  Stream<RepositorySnapshot<List<PlantEvent>>> watchEvents(
    String propertyId,
    String itemId,
  ) => _items(propertyId)
      .doc(itemId)
      .collection('events')
      .snapshots(includeMetadataChanges: true)
      .map((s) {
        final events =
            s.docs
                .map(
                  (d) => FirestoreMapping.eventFromMap(
                    propertyId,
                    itemId,
                    d.id,
                    d.data(),
                  ),
                )
                .toList()
              ..sort((a, b) {
                final date = b.activityDate.compareTo(a.activityDate);
                return date != 0 ? date : b.recordedAt.compareTo(a.recordedAt);
              });
        return RepositorySnapshot(
          events,
          isFromCache: s.metadata.isFromCache,
          hasPendingWrites: s.metadata.hasPendingWrites,
        );
      });
  @override
  void savePlant(ManagedPlant plant, {PlantEvent? plantingEvent}) {
    final batch = firestore.batch();
    final item = _items(plant.propertyId).doc(plant.id);
    batch.set(item, FirestoreMapping.plantToMap(plant));
    if (plantingEvent != null) {
      if (plantingEvent.itemId != plant.id ||
          plantingEvent.propertyId != plant.propertyId) {
        throw ArgumentError('Planting activity must belong to this plant');
      }
      batch.set(
        item.collection('events').doc(plantingEvent.id),
        FirestoreMapping.eventToMap(plantingEvent),
      );
    }
    _observe(plant.id, batch.commit());
  }

  @override
  Stream<List<Taxon>> watchTaxa(String propertyId) => firestore
      .collection('properties')
      .doc(propertyId)
      .collection('taxa')
      .snapshots(includeMetadataChanges: true)
      .map(
        (s) => s.docs
            .map((d) => FirestoreMapping.taxonFromMap(d.id, d.data()))
            .toList(),
      );
  @override
  void saveTaxon(String propertyId, Taxon taxon) => _observe(
    taxon.id,
    firestore
        .collection('properties')
        .doc(propertyId)
        .collection('taxa')
        .doc(taxon.id)
        .set(FirestoreMapping.taxonToMap(taxon)),
  );
  @override
  Stream<List<MapIcon>> watchIcons(String propertyId) => firestore
      .collection('properties')
      .doc(propertyId)
      .collection('icons')
      .snapshots(includeMetadataChanges: true)
      .map((s) => s.docs.map((d) => IconMapping.read(d.id, d.data())).toList());
  @override
  void saveIcon(String propertyId, MapIcon icon) => _observe(
    icon.id,
    firestore
        .collection('properties')
        .doc(propertyId)
        .collection('icons')
        .doc(icon.id)
        .set(IconMapping.write(icon)),
  );

  @override
  void renameIcon(String propertyId, String iconId, String name) => _observe(
    iconId,
    firestore
        .collection('properties')
        .doc(propertyId)
        .collection('icons')
        .doc(iconId)
        .update({'name': requiredText(name, 'Icon name')}),
  );

  @override
  void deleteIcon(String propertyId, String iconId) => _observe(
    iconId,
    firestore
        .collection('properties')
        .doc(propertyId)
        .collection('icons')
        .doc(iconId)
        .update(IconMapping.write(MapIcon.deleted(id: iconId))),
  );

  @override
  void appendEvent(PlantEvent event) => _observe(
    event.id,
    _items(event.propertyId)
        .doc(event.itemId)
        .collection('events')
        .doc(event.id)
        .set(FirestoreMapping.eventToMap(event)),
  );
  @override
  void updatePlant(ManagedPlant plant) =>
      _observe(plant.id, _updatePlant(plant));
  Future<void> _updatePlant(ManagedPlant plant) async {
    final item = _items(plant.propertyId).doc(plant.id);
    final old = await item.get();
    final batch = firestore.batch();
    batch.update(item, FirestoreMapping.editablePlantToMap(plant));
    if (old.data()?['plantedOn'] != plant.plantedOn) {
      final history = await item
          .collection('events')
          .where('type', isEqualTo: 'planting')
          .get();
      final events = history.docs
          .where((e) => e.data()['taskId'] == null)
          .toList();
      for (final e in events) {
        _audit(batch, plant.propertyId, plant.id, e.id, e.data(), 'edited');
        batch.delete(e.reference);
      }
      if (plant.plantedOn != null) {
        final owner = await _cachedProperty(
          firestore.collection('properties').doc(plant.propertyId),
        );
        final id = events.firstOrNull?.id ?? const Uuid().v4();
        final event = PlantEvent(
          id: id,
          propertyId: plant.propertyId,
          itemId: plant.id,
          authorId: events.isEmpty
              ? currentUserId?.call() ?? owner.data()!['ownerId'] as String
              : events.first.data()['authorId'] as String,
          type: ActivityType.planting,
          occurredAt: parseCalendarDate(plant.plantedOn!).toUtc(),
          activityDate: plant.plantedOn!,
          recordedAt: events.isEmpty
              ? DateTime.now().toUtc()
              : (events.first.data()['recordedAt'] as Timestamp).toDate(),
        );
        batch.set(
          item.collection('events').doc(id),
          FirestoreMapping.eventToMap(event),
        );
      }
    }
    await batch.commit();
  }

  @override
  Stream<RepositorySnapshot<List<OrchardTask>>> watchTasks(String propertyId) =>
      firestore
          .collection('properties')
          .doc(propertyId)
          .collection('tasks')
          .snapshots(includeMetadataChanges: true)
          .map(
            (s) => RepositorySnapshot(
              s.docs
                  .map(
                    (d) => FirestoreMapping.taskFromMap(
                      propertyId,
                      d.id,
                      d.data(),
                    ),
                  )
                  .toList()
                ..sort(
                  (a, b) =>
                      (a.dueDate ?? '9999').compareTo(b.dueDate ?? '9999'),
                ),
              isFromCache: s.metadata.isFromCache,
              hasPendingWrites: s.metadata.hasPendingWrites,
            ),
          );
  @override
  void saveTask(OrchardTask task) => _observe(
    task.id,
    firestore
        .collection('properties')
        .doc(task.propertyId)
        .collection('tasks')
        .doc(task.id)
        .set(FirestoreMapping.taskToMap(task)),
  );

  @override
  void saveTaskGroup(List<OrchardTask> tasks) {
    if (tasks.isEmpty ||
        tasks.length > 400 ||
        tasks.first.groupId == null ||
        tasks.any(
          (t) =>
              t.propertyId != tasks.first.propertyId ||
              t.groupId != tasks.first.groupId,
        ) ||
        tasks.map((t) => t.itemId ?? t.sectionId ?? t.cropId).toSet().length !=
            tasks.length ||
        tasks.map((t) => t.id).toSet().length != tasks.length) {
      throw ArgumentError('Invalid task group');
    }
    final batch = firestore.batch();
    for (final task in tasks) {
      batch.set(
        firestore
            .collection('properties')
            .doc(task.propertyId)
            .collection('tasks')
            .doc(task.id),
        FirestoreMapping.taskToMap(task),
      );
    }
    _observe(tasks.first.groupId!, batch.commit());
  }

  CollectionReference<Map<String, dynamic>> _collection(
    String propertyId,
    String name,
  ) => firestore.collection('properties').doc(propertyId).collection(name);
  Stream<RepositorySnapshot<List<T>>> _landscapeStream<T>(
    String propertyId,
    String name,
    T Function(String, Map<String, dynamic>) decode,
  ) => _collection(propertyId, name)
      .snapshots(includeMetadataChanges: true)
      .map(
        (s) => RepositorySnapshot(
          s.docs.map((d) => decode(d.id, d.data())).toList(),
          isFromCache: s.metadata.isFromCache,
          hasPendingWrites: s.metadata.hasPendingWrites,
        ),
      );
  @override
  Stream<RepositorySnapshot<List<OrchardSection>>> watchSections(
    String propertyId,
  ) => _landscapeStream(
    propertyId,
    'sections',
    (id, d) => LandscapeMapping.readSection(propertyId, id, d),
  );
  @override
  void saveSection(OrchardSection section) => _observe(
    section.id,
    _collection(
      section.propertyId,
      'sections',
    ).doc(section.id).set(LandscapeMapping.section(section, native: true)),
  );
  @override
  Stream<RepositorySnapshot<List<CropPlanting>>> watchCrops(
    String propertyId,
  ) => _landscapeStream(
    propertyId,
    'crops',
    (id, d) => LandscapeMapping.readCrop(propertyId, id, d),
  );
  @override
  void saveCrop(CropPlanting crop) => _observe(
    crop.id,
    _collection(
      crop.propertyId,
      'crops',
    ).doc(crop.id).set(LandscapeMapping.crop(crop, native: true)),
  );
  @override
  Stream<RepositorySnapshot<List<CropHarvest>>> watchCropHarvests(
    String propertyId,
  ) => _landscapeStream(
    propertyId,
    'cropHarvests',
    (id, d) => LandscapeMapping.readHarvest(propertyId, id, d),
  );
  @override
  void appendCropHarvest(CropHarvest harvest) => _observe(
    harvest.id,
    _collection(
      harvest.propertyId,
      'cropHarvests',
    ).doc(harvest.id).set(LandscapeMapping.harvest(harvest, native: true)),
  );

  @override
  Stream<List<TaskPlan>> watchTaskPlans(String propertyId) =>
      _collection(propertyId, 'taskPlans')
          .snapshots(includeMetadataChanges: true)
          .map(
            (s) => [
              for (final d in s.docs)
                WorkMapping.readPlan(propertyId, d.id, d.data()),
            ],
          );
  @override
  void saveTaskPlan(TaskPlan plan) => _observe(
    plan.id,
    _collection(
      plan.propertyId,
      'taskPlans',
    ).doc(plan.id).set(WorkMapping.plan(plan, native: true)),
  );
  @override
  Future<void> saveTaskDefinition(
    TaskPlan plan,
    List<OrchardTask> changes,
  ) async {
    if (changes.any((t) => t.propertyId != plan.propertyId)) {
      throw ArgumentError('Tasks must belong to this orchard');
    }
    // The first batch makes the parent visible to all subsequent child writes.
    var batch = firestore.batch();
    batch.set(
      _collection(plan.propertyId, 'taskPlans').doc(plan.id),
      WorkMapping.plan(plan, native: true),
    );
    var count = 1;
    for (final t in changes) {
      if (count == 400) {
        _observe(plan.id, batch.commit());
        batch = firestore.batch();
        count = 0;
      }
      batch.set(
        _collection(plan.propertyId, 'tasks').doc(t.id),
        FirestoreMapping.taskToMap(t),
      );
      count++;
    }
    if (count > 0) {
      _observe(plan.id, batch.commit());
    }
  }

  @override
  void saveTaskWithEvent(OrchardTask task, PlantEvent? event) {
    if (event != null &&
        (event.taskId != task.id ||
            event.itemId != task.itemId ||
            event.propertyId != task.propertyId)) {
      throw ArgumentError('Invalid completion event');
    }
    final batch = firestore.batch();
    batch.set(
      _collection(task.propertyId, 'tasks').doc(task.id),
      FirestoreMapping.taskToMap(task),
    );
    if (task.itemId != null) {
      final reference = _items(task.propertyId)
          .doc(task.itemId)
          .collection('events')
          .doc(linkedEventId(task.id));
      if (event == null) {
        batch.delete(reference);
      } else {
        batch.set(reference, FirestoreMapping.eventToMap(event));
      }
    }
    _observe(task.id, batch.commit());
  }

  @override
  void updateEvent(PlantEvent event) => _observe(event.id, _editEvent(event));
  Future<void> _editEvent(PlantEvent event) async {
    final reference = _items(event.propertyId)
        .doc(event.itemId)
        .collection('events')
        .doc(event.id);
    final old = await reference.get();
    if (!old.exists) throw StateError('Activity unavailable');
    final batch = firestore.batch();
    _audit(
      batch,
      event.propertyId,
      event.itemId,
      event.id,
      old.data()!,
      'edited',
    );
    batch.update(reference, FirestoreMapping.eventToMap(event));
    await batch.commit();
  }

  void _audit(
    WriteBatch batch,
    String orchard,
    String item,
    String event,
    Map<String, dynamic> value,
    String action,
  ) {
    final id = const Uuid().v4();
    batch.set(_collection(orchard, RecordKind.activityRevision.name).doc(id), {
      'id': id,
      'itemId': item,
      'eventId': event,
      'action': action,
      'changedAt': DateTime.now().toUtc().toIso8601String(),
      'event': value,
    });
  }

  @override
  void deleteEvent(PlantEvent event) => _observe(event.id, _deleteEvent(event));
  Future<void> _deleteEvent(PlantEvent event) async {
    final old = await _items(event.propertyId)
        .doc(event.itemId)
        .collection('events')
        .doc(event.id)
        .get();
    if (!old.exists) return;
    final batch = firestore.batch();
    batch.delete(
      _items(event.propertyId)
          .doc(event.itemId)
          .collection('events')
          .doc(event.id),
    );
    _audit(
      batch,
      event.propertyId,
      event.itemId,
      event.id,
      old.data()!,
      'deleted',
    );
    if (event.taskId != null) {
      batch.update(_collection(event.propertyId, 'tasks').doc(event.taskId), {
        'status': 'open',
        'completedOn': null,
      });
    }
    await batch.commit();
  }

  @override
  void saveRowOrder(String propertyId, String sectionId, List<String> ids) {
    if (ids.length > 400 || ids.toSet().length != ids.length) {
      throw ArgumentError('Reorder at most 400 plants at once');
    }
    final batch = firestore.batch();
    for (var i = 0; i < ids.length; i++) {
      batch.update(_items(propertyId).doc(ids[i]), {'rowOrder': i.toDouble()});
    }
    _observe(sectionId, batch.commit());
  }

  Future<void> _removePlantFiles(
    String propertyId,
    DocumentSnapshot<Map<String, dynamic>> plant,
  ) async {
    final reference = plant.reference;
    for (final child in ['events', 'photos']) {
      final records = await reference
          .collection(child)
          .get(const GetOptions(source: Source.server));
      for (final doc in records.docs) {
        final path = doc.data()['storagePath'];
        if (path is String) {
          if (!path.startsWith('properties/$propertyId/')) {
            throw StateError('Photo path does not belong to orchard');
          }
          if (storage == null) {
            throw StateError('Photo storage is not configured');
          }
          try {
            await storage!.ref(path).delete();
          } on FirebaseException catch (e) {
            if (e.code != 'object-not-found') rethrow;
          }
        }
        await doc.reference.delete();
      }
    }
    await reference.delete();
  }

  Future<void> _deleteTargets(
    String propertyId,
    Set<String> sectionIds,
    Set<String> plantIds,
    Set<String> cropIds,
  ) async {
    final deletedPlans = <String>{};
    final deletedTasks = <String>{};
    for (final collection in ['taskPlans', 'tasks', 'cropHarvests']) {
      final records = await _collection(
        propertyId,
        collection,
      ).get(const GetOptions(source: Source.server));
      for (final d in records.docs) {
        final v = d.data();
        if (deletedPlans.contains(v['planId']) ||
            plantIds.contains(v['itemId']) ||
            sectionIds.contains(v['sectionId']) ||
            cropIds.contains(v['cropId'])) {
          if (collection == 'taskPlans') deletedPlans.add(d.id);
          if (collection == 'tasks') {
            deletedTasks.add(d.id);
            if (v['itemId'] is String && !plantIds.contains(v['itemId'])) {
              final linked = await _items(propertyId)
                  .doc(v['itemId'] as String)
                  .collection('events')
                  .where('taskId', isEqualTo: d.id)
                  .get(const GetOptions(source: Source.server));
              for (final event in linked.docs) {
                await event.reference.delete();
              }
            }
          }
          await d.reference.delete();
        }
      }
    }
    for (final id in plantIds) {
      final plant = await _items(propertyId)
          .doc(id)
          .get(const GetOptions(source: Source.server));
      if (plant.exists) await _removePlantFiles(propertyId, plant);
    }
    for (final id in cropIds) {
      await _collection(propertyId, 'crops').doc(id).delete();
    }
    for (final id in sectionIds.toList().reversed) {
      await _collection(propertyId, 'sections').doc(id).delete();
    }
    for (final kind in [RecordKind.photo, RecordKind.activityRevision]) {
      final records = await _collection(
        propertyId,
        kind.name,
      ).get(const GetOptions(source: Source.server));
      for (final d in records.docs.where(
        (d) => plantIds.contains(d.data()['itemId']),
      )) {
        final path = d.data()['storagePath'];
        if (kind == RecordKind.photo &&
            path is String &&
            path.startsWith('properties/$propertyId/items/')) {
          if (storage == null) throw StateError('Photo storage unavailable');
          try {
            await storage!.ref(path).delete();
          } on FirebaseException catch (e) {
            if (e.code != 'object-not-found') rethrow;
          }
        }
        await d.reference.delete();
      }
    }
    final remaining = await _collection(
      propertyId,
      'tasks',
    ).get(const GetOptions(source: Source.server));
    for (final d in remaining.docs) {
      final v = d.data();
      if (deletedPlans.contains(v['planId']) ||
          deletedTasks.contains(d.id) ||
          plantIds.contains(v['itemId']) ||
          sectionIds.contains(v['sectionId']) ||
          cropIds.contains(v['cropId'])) {
        await d.reference.delete();
      }
    }
  }

  @override
  Future<void> deletePlant(String propertyId, String id) =>
      _deleteTargets(propertyId, {}, {id}, {});
  @override
  Future<void> deleteSection(String propertyId, String id) async {
    final records = await _collection(
      propertyId,
      'sections',
    ).get(const GetOptions(source: Source.server));
    final sections = [
      for (final d in records.docs)
        LandscapeMapping.readSection(propertyId, d.id, d.data()),
    ];
    final ids = sectionDescendants(id, sections);
    final plants = await _items(propertyId)
        .get(const GetOptions(source: Source.server));
    final crops = await _collection(
      propertyId,
      'crops',
    ).get(const GetOptions(source: Source.server));
    await _deleteTargets(
      propertyId,
      ids,
      plants.docs
          .where((p) => ids.contains(p.data()['sectionId']))
          .map((p) => p.id)
          .toSet(),
      crops.docs
          .where((c) => ids.contains(c.data()['sectionId']))
          .map((c) => c.id)
          .toSet(),
    );
  }

  @override
  Stream<List<SeedTray>> watchSeedTrays(String propertyId) =>
      watchRecords(propertyId, RecordKind.seedTray).map(
        (records) => [
          for (final r in records) SeedTrayMapping.readTray(propertyId, r),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      );
  @override
  Stream<Map<TrayPosition, TrayAssignment>> watchTrayCells(
    String propertyId,
    String trayId,
  ) => _collection(propertyId, RecordKind.seedCell.name)
      .where('trayId', isEqualTo: trayId)
      .snapshots(includeMetadataChanges: true)
      .map(
        (s) => Map.fromEntries(
          s.docs.map(
            (d) => SeedTrayMapping.readCell({...d.data(), 'id': d.id}),
          ),
        ),
      );
  @override
  Future<void> createSeedTray(SeedTray tray) async {
    _observe(
      tray.id,
      _collection(
        tray.propertyId,
        RecordKind.seedTray.name,
      ).doc(tray.id).set(SeedTrayMapping.tray(tray)),
    );
  }

  @override
  Future<void> renameSeedTray(
    String propertyId,
    String trayId,
    String name,
  ) async {
    _observe(
      trayId,
      _collection(
        propertyId,
        RecordKind.seedTray.name,
      ).doc(trayId).update({'name': requiredText(name, 'Tray name')}),
    );
  }

  @override
  Future<void> assignTrayCells(
    SeedTray tray,
    Set<TrayPosition> positions,
    TrayAssignment assignment, {
    List<SeedPacketPhoto> packetPhotos = const [],
  }) async {
    tray.validateSelection(positions);
    validatePacketPhotos(assignment, packetPhotos);
    final batch = firestore.batch();
    for (final p in positions) {
      batch.set(
        _collection(
          tray.propertyId,
          RecordKind.seedCell.name,
        ).doc(p.recordId(tray.id)),
        SeedTrayMapping.cell(tray, p, assignment),
      );
    }
    for (final photo in packetPhotos) {
      batch.set(
        _collection(tray.propertyId, RecordKind.photo.name).doc(photo.id),
        SeedTrayMapping.packetPhoto(tray, photo, connected: true),
      );
    }
    _observe(tray.id, batch.commit());
  }

  @override
  Future<void> clearTrayCells(
    SeedTray tray,
    Set<TrayPosition> positions,
  ) async {
    tray.validateSelection(positions);
    final batch = firestore.batch();
    for (final p in positions) {
      batch.delete(
        _collection(
          tray.propertyId,
          RecordKind.seedCell.name,
        ).doc(p.recordId(tray.id)),
      );
    }
    _observe(tray.id, batch.commit());
  }

  @override
  Future<void> setTrayTransplantDate(
    SeedTray tray,
    Set<TrayPosition> positions,
    String? date,
  ) async {
    tray.validateSelection(positions);
    if (date != null) parseCalendarDate(date);
    final current = await watchTrayCells(tray.propertyId, tray.id).first;
    for (final p in positions) {
      current[p]?.withTransplantDate(date);
    }
    final batch = firestore.batch();
    for (final p in positions.where(current.containsKey)) {
      batch.update(
        _collection(
          tray.propertyId,
          RecordKind.seedCell.name,
        ).doc(p.recordId(tray.id)),
        {'transplantedOn': date},
      );
    }
    _observe(tray.id, batch.commit());
  }

  @override
  Future<void> deleteSeedTray(String propertyId, String trayId) async {
    final reference = _collection(
      propertyId,
      RecordKind.seedTray.name,
    ).doc(trayId);
    final doc = await reference.get(const GetOptions(source: Source.server));
    if (!doc.exists) return;
    final tray = SeedTrayMapping.readTray(propertyId, {
      ...doc.data()!,
      'id': trayId,
    });
    // Block concurrent cell/photo creation while resumable cleanup runs.
    await reference.update({'deleting': true});
    final photos = await _collection(propertyId, RecordKind.photo.name)
        .where('itemId', isEqualTo: trayId)
        .get(const GetOptions(source: Source.server));
    for (final p in photos.docs) {
      final path = p.data()['storagePath'];
      if (path is! String ||
          !path.startsWith('properties/$propertyId/items/$trayId/photos/')) {
        throw StateError('Unexpected packet photo path');
      }
      if (storage == null && p.data()['state'] == 'uploaded') {
        throw StateError('Photo storage unavailable');
      }
      if (storage != null) {
        try {
          await storage!.ref(path).delete();
        } on FirebaseException catch (e) {
          if (e.code != 'object-not-found') rethrow;
        }
      }
    }
    final refs = <DocumentReference<Map<String, dynamic>>>[
      for (final p in tray.positions)
        _collection(
          propertyId,
          RecordKind.seedCell.name,
        ).doc(p.recordId(trayId)),
      for (final p in photos.docs) p.reference,
    ];
    for (var offset = 0; offset < refs.length; offset += 400) {
      final batch = firestore.batch();
      for (final r in refs.skip(offset).take(400)) {
        batch.delete(r);
      }
      await batch.commit();
    }
    await reference.delete();
  }

  @override
  Stream<List<Map<String, dynamic>>> watchRecords(
    String orchard,
    RecordKind kind,
  ) => _collection(orchard, kind.name)
      .snapshots(includeMetadataChanges: true)
      .map(
        (s) => [
          for (final d in s.docs) {...d.data(), 'id': d.id},
        ],
      );
  @override
  Future<void> putRecord(
    String orchard,
    RecordKind kind,
    String id,
    Map<String, dynamic> record,
  ) async {
    // Await acknowledgement only for the upload worker, not field-entry writes.
    final batch = firestore.batch();
    batch.set(_collection(orchard, kind.name).doc(id), {...record, 'id': id});
    if (kind == RecordKind.taskAppearance) {
      TaskAppearance.read(record);
    }
    if (kind == RecordKind.foraging && record['parentId'] == null) {
      final public = firestore
          .collection('publicResources')
          .doc('${orchard}_$id');
      if (record['public'] == true) {
        batch.set(public, {
          'id': id,
          'orchard': orchard,
          for (final key in [
            'name',
            'taxonId',
            'latitude',
            'longitude',
            'startMonth',
            'endMonth',
          ])
            key: record[key],
        });
      } else {
        batch.delete(public);
      }
    }
    _observe(id, batch.commit());
  }

  @override
  Future<void> removeRecord(String orchard, RecordKind kind, String id) async {
    if (kind == RecordKind.photo && storage != null) {
      final d = await _collection(orchard, kind.name).doc(id).get();
      final path = d.data()?['storagePath'];
      if (path is String && path.startsWith('properties/$orchard/items/')) {
        try {
          await storage!.ref(path).delete();
        } on FirebaseException catch (e) {
          if (e.code != 'object-not-found') rethrow;
        }
      }
    }
    _observe(id, _collection(orchard, kind.name).doc(id).delete());
  }

  @override
  Future<void> clearDeviceCache() async {
    await firestore.terminate();
    await firestore.clearPersistence();
  }
}
