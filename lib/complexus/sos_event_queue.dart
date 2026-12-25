import 'dart:convert';

// Complexus Limited additions: durable local queue for Traccar SOS uploads.
class SosDeliveryEvent {
  SosDeliveryEvent({
    required this.id,
    required this.uuid,
    required this.timestamp,
    this.nativeEventId,
    this.attempts = 0,
    this.delivered = false,
    this.deliveredAt,
  });

  final String id;
  final String uuid;
  final int timestamp;
  String? nativeEventId;
  int attempts;
  bool delivered;
  int? deliveredAt;

  Map<String, Object?> toJson() => {
    'id': id,
    'uuid': uuid,
    'timestamp': timestamp,
    'alarm': 'sos',
    'sos': true,
    'source': 'b10_ibeacon',
    'beaconUuid': uuid,
    'nativeEventId': nativeEventId,
    'attempts': attempts,
    'delivered': delivered,
    'deliveredAt': deliveredAt,
  };

  factory SosDeliveryEvent.fromJson(Map<dynamic, dynamic> json) =>
      SosDeliveryEvent(
        id: json['id'] as String,
        uuid: json['uuid'] as String,
        timestamp: json['timestamp'] as int,
        nativeEventId: json['nativeEventId'] as String?,
        attempts: json['attempts'] as int? ?? 0,
        delivered: json['delivered'] as bool? ?? false,
        deliveredAt: json['deliveredAt'] as int?,
      );
}

class SosEventQueue {
  // Timestamp getter for logging - use DateTime.now().millisecondsSinceEpoch for consistency
  DateTime get timestamp => DateTime.now();

  final List<SosDeliveryEvent> events = [];
  
  /// Isolate names to check for debug mode (e.g., 'flutter')
  final Set<String> isolates = {};

  List<SosDeliveryEvent> get pending =>
      events.where((event) => !event.delivered).toList(growable: false);

  List<SosDeliveryEvent> get deliveryPending =>
      pending
          .where((event) => event.nativeEventId == null)
          .toList(growable: false);

  bool containsEquivalent(
    String uuid,
    DateTime timestamp, {
    required Duration within,
  }) {
    final millis = timestamp.millisecondsSinceEpoch;
    return events.any(
      (event) =>
          event.uuid == uuid &&
          (event.timestamp - millis).abs() < within.inMilliseconds,
    );
  }

  /// Debug logging helper that always logs in debug builds.
  void debugPrint(Object? message) {
    // Check if we're running on an isolate named 'flutter' (debug build indicator)
    final isDebug = isolates.contains('flutter');
    if (isDebug) {
      debugPrint('[SOS_QUEUE] $message');
    }
  }

  String toJson() => jsonEncode(events.map((event) => event.toJson()).toList());

  void loadJson(String value) {
    final decoded = jsonDecode(value) as List<dynamic>;
    events
      ..clear()
      ..addAll(
        decoded.map(
          (item) => SosDeliveryEvent.fromJson(item as Map<dynamic, dynamic>),
        ),
      );
  }

  void add(String uuid, DateTime timestamp) {
    final millis = timestamp.millisecondsSinceEpoch;
    final id = '$millis-$uuid';
    if (events.any((event) => event.id == id)) return;
    events.add(SosDeliveryEvent(id: id, uuid: uuid, timestamp: millis));
  }

  void importNative({
    required String id,
    required String uuid,
    required DateTime timestamp,
    required bool workerManaged,
    required bool delivered,
    required Duration duplicateWindow,
  }) {
    final millis = timestamp.millisecondsSinceEpoch;
    SosDeliveryEvent? event;
    for (final queued in events) {
      if (queued.id == id ||
          (queued.uuid == uuid &&
              (queued.timestamp - millis).abs() <
                  duplicateWindow.inMilliseconds)) {
        event = queued;
        break;
      }
    }
    if (event != null) {
      if (workerManaged) {
        event.nativeEventId = id;
      } else if (event.nativeEventId == id) {
        event.nativeEventId = null;
      }
      if (delivered) {
        event.delivered = true;
        event.deliveredAt ??= DateTime.now().millisecondsSinceEpoch;
      }
      return;
    }
    events.add(
      SosDeliveryEvent(
        id: id,
        uuid: uuid,
        timestamp: millis,
        nativeEventId: workerManaged ? id : null,
        delivered: delivered,
        deliveredAt: delivered ? DateTime.now().millisecondsSinceEpoch : null,
      ),
    );
  }

  Future<bool?> deliverNext({
    required Future<bool> Function(String uuid) send,
    required Future<void> Function() persist,
  }) async {
    final waiting = deliveryPending;
    if (waiting.isEmpty) return null;
    final next = waiting.first;
    
    debugPrint(
      '[$timestamp] [SOS_DELIVER] Attempting to deliver event id=${next.id}, uuid=${next.uuid}, attempts=${next.attempts}',
    );
    
    next.attempts++;
    try {
      final delivered = await send(next.uuid);
      if (delivered) {
        next.delivered = true;
        next.deliveredAt = DateTime.now().millisecondsSinceEpoch;
        debugPrint(
          '[$timestamp] [SOS_DELIVER] Successfully delivered event id=${next.id}, uuid=${next.uuid} at ${next.deliveredAt}',
        );
      } else {
        debugPrint('[$timestamp] [SOS_DELIVER] Failed to deliver event id=${next.id}');
      }
      return delivered;
    } finally {
      await persist();
      debugPrint(
        '[$timestamp] [SOS_DELIVER] Persisted queue after delivery attempt, pending count: ${pending.length}',
      );
    }
  }
}
