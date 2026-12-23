import 'dart:async';
import 'dart:typed_data';

import 'package:fardriver/fardriver.dart';
import 'package:universal_ble/universal_ble.dart';

class ScanHit {
  ScanHit(this.id, this.name, this.rssi);
  final String id;
  final String name;
  int rssi;

  /// Looks like a FarDriver dongle or a controller's own model name.
  bool get recognised {
    final n = name.toUpperCase();
    return n.contains('YUANQU') || n.contains('CONTROL') || n.contains('FARDRIVER') || Nameplate.parse(name) != null || RegExp(r'^ND\d{4,6}').hasMatch(n);
  }
}

/// Bluetooth, as much of it as the app needs.
abstract class Radio {
  /// Null when Bluetooth is ready, otherwise a sentence saying what is wrong.
  Future<String?> prepare();

  /// Starts scanning. Cancel the subscription to stop.
  Stream<ScanHit> scan();
  Future<Transport> open(String deviceId);
}

class NoRadio implements Radio {
  @override
  Future<String?> prepare() async => 'Bluetooth is not available here.';
  @override
  Stream<ScanHit> scan() => const Stream.empty();
  @override
  Future<Transport> open(String deviceId) => throw StateError('no radio');
}

class BleRadio implements Radio {
  @override
  Future<String?> prepare() async {
    try {
      await UniversalBle.requestPermissions();
    } catch (_) {
      return 'Bluetooth permission was refused. Allow "Nearby devices" for Phase in the phone\'s settings.';
    }
    final state = await UniversalBle.getBluetoothAvailabilityState();
    return switch (state) {
      AvailabilityState.poweredOn => null,
      AvailabilityState.poweredOff => 'Bluetooth is switched off.',
      AvailabilityState.unauthorized => 'Phase is not allowed to use Bluetooth. Allow it in the phone\'s settings.',
      AvailabilityState.unsupported => 'This phone has no Bluetooth Low Energy.',
      _ => 'Bluetooth is not ready yet. Try again in a moment.',
    };
  }

  @override
  Stream<ScanHit> scan() {
    late final StreamController<ScanHit> out;
    StreamSubscription<BleDevice>? sub;
    out = StreamController<ScanHit>(
      onListen: () async {
        sub = UniversalBle.scanStream.listen((d) {
          final name = (d.name ?? '').trim();
          if (name.isEmpty) return;
          out.add(ScanHit(d.deviceId, name, d.rssi ?? -100));
        });
        try {
          await UniversalBle.startScan();
        } catch (e) {
          out.addError(e);
        }
      },
      onCancel: () async {
        await sub?.cancel();
        try {
          await UniversalBle.stopScan();
        } catch (_) {}
      },
    );
    return out.stream;
  }

  @override
  Future<Transport> open(String deviceId) async {
    final t = BleTransport(deviceId);
    await t.open();
    return t;
  }
}

/// The dongle's serial bridge: one characteristic that both notifies and
/// accepts writes.
class BleTransport implements Transport {
  BleTransport(this.deviceId);
  final String deviceId;

  final _in = StreamController<List<int>>.broadcast();
  StreamSubscription<Uint8List>? _values;
  StreamSubscription<bool>? _link;
  String? _service;
  String? _characteristic;
  bool _closed = false;

  static bool _is(String uuid, String short) => uuid.toLowerCase().contains('0000$short-');

  Future<void> open() async {
    await UniversalBle.connect(deviceId, timeout: const Duration(seconds: 15));
    final services = await UniversalBle.discoverServices(deviceId);

    BleCharacteristic? pick(BleService s, String short) =>
        s.characteristics.where((c) => _is(c.uuid, short)).firstOrNull;
    bool usable(BleCharacteristic c) =>
        c.properties.contains(CharacteristicProperty.notify) &&
        (c.properties.contains(CharacteristicProperty.writeWithoutResponse) || c.properties.contains(CharacteristicProperty.write));

    for (final s in services.where((s) => _is(s.uuid, 'ffe0'))) {
      final c = pick(s, 'ffec') ?? pick(s, 'ffe1') ?? s.characteristics.where(usable).firstOrNull;
      if (c != null) {
        _service = s.uuid;
        _characteristic = c.uuid;
        break;
      }
    }
    if (_service == null) {
      await UniversalBle.disconnect(deviceId);
      throw StateError('This device does not offer the FarDriver serial service.');
    }

    _values = UniversalBle.characteristicValueStream(deviceId, _characteristic!).listen(_in.add);
    _link = UniversalBle.connectionStream(deviceId).listen((up) {
      if (!up) close();
    });
    await UniversalBle.subscribeNotifications(deviceId, _service!, _characteristic!);
  }

  @override
  Stream<List<int>> get incoming => _in.stream;

  @override
  int get maxChunk => 20;

  @override
  Future<void> send(List<int> bytes) =>
      UniversalBle.write(deviceId, _service!, _characteristic!, Uint8List.fromList(bytes), withoutResponse: true);

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    await _values?.cancel();
    await _link?.cancel();
    try {
      await UniversalBle.disconnect(deviceId);
    } catch (_) {}
    await _in.close();
  }
}
