import 'dart:convert';

// Complexus Limited additions: durable local queue for Traccar SOS uploads.
class SosDeliveryEvent {
  SosDeliveryEvent({
    required this.id,
    required this.uuid,
    required this.timestamp,
    this.attempts = 0,
    this.delivered = false,
    this.deliveredAt,
  });

  final String id;
  final String uuid;
  final int timestamp;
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
    'attempts': attempts,
    'delivered': delivered,
    'deliveredAt': deliveredAt,
  };

  factory SosDeliveryEvent.fromJson(Map<dynamic, dynamic> json) =>
      SosDeliveryEvent(
        id: json['id'] as String,
        uuid: json['uuid'] as String,
        timestamp: json['timestamp'] as int,
        attempts: json['attempts'] as int? ?? 0,
        delivered: json['delivered'] as bool? ?? false,
        deliveredAt: json['deliveredAt'] as int?,
      );
}

class SosEventQueue {
  final List<SosDeliveryEvent> events = [];

  List<SosDeliveryEvent> get pending =>
      events.where((event) => !event.delivered).toList(growable: false);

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

  Future<bool?> deliverNext({
    required Future<bool> Function(String uuid) send,
    required Future<void> Function() persist,
  }) async {
    final waiting = pending;
    if (waiting.isEmpty) return null;
    final next = waiting.first;

    next.attempts++;
    try {
      final delivered = await send(next.uuid);
      if (delivered) {
        next.delivered = true;
        next.deliveredAt = DateTime.now().millisecondsSinceEpoch;
      }
      return delivered;
    } finally {
      await persist();
    }
  }
}
