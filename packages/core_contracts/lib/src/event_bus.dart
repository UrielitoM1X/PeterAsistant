import 'dart:async';

/// Marker interface for all internal cross-module domain events.
abstract interface class DomainEvent {
  DateTime get occurredAtUtc;
}

/// Decoupled in-memory event bus used for communication between feature modules.
abstract interface class EventBus {
  void publish(DomainEvent event);
  Stream<T> on<T extends DomainEvent>();
  Future<void> dispose();
}

final class InMemoryEventBus implements EventBus {
  final StreamController<DomainEvent> _controller =
      StreamController<DomainEvent>.broadcast();

  @override
  void publish(DomainEvent event) {
    if (!_controller.isClosed) {
      _controller.add(event);
    }
  }

  @override
  Stream<T> on<T extends DomainEvent>() {
    return _controller.stream.where((event) => event is T).cast<T>();
  }

  @override
  Future<void> dispose() => _controller.close();
}
