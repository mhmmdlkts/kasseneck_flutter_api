// Ueber welches Bluetooth-Merkmal gedruckt wird.
//
// Geprueft wird der echte Druckweg (`KeckPrinter.bluetooth`) bis hinunter zum
// Funk: ersetzt ist nur die Plattformseite von flutter_blue_plus. Wie ein
// echtes Geraet bestaetigt sie jedes Schreiben, auch das in den Geraetenamen.
// Genau das war der Fehler: alles galt als gesendet, Papier kam keines.
import 'dart:async';

import 'package:flutter_blue_plus_platform_interface/flutter_blue_plus_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kasseneck_api/printing.dart';

/// Ein Merkmal: Dienst, Kennung, beschreibbar.
typedef _Merkmal = ({String dienst, String id, bool schreibbar});

_Merkmal _w(String dienst, String id) => (dienst: dienst, id: id, schreibbar: true);
_Merkmal _r(String dienst, String id) => (dienst: dienst, id: id, schreibbar: false);

/// Funkseite mit einem Drucker, dessen Merkmale der Test vorgibt.
final class _Funk extends FlutterBluePlusPlatform {
  List<_Merkmal> merkmale = const [];

  /// Merkmale, die jedes Schreiben ablehnen.
  Set<String> lehntAb = const {};

  /// Was je Merkmal angekommen ist, in der Reihenfolge des ersten Schreibens.
  final angekommen = <String, List<int>>{};

  final _verbindung = StreamController<BmConnectionStateResponse>.broadcast();
  final _dienste = StreamController<BmDiscoverServicesResult>.broadcast();
  final _geschrieben = StreamController<BmCharacteristicData>.broadcast();

  @override
  Stream<BmConnectionStateResponse> get onConnectionStateChanged => _verbindung.stream;
  @override
  Stream<BmDiscoverServicesResult> get onDiscoveredServices => _dienste.stream;
  @override
  Stream<BmCharacteristicData> get onCharacteristicWritten => _geschrieben.stream;

  @override
  Future<BmBluetoothAdapterState> getAdapterState(BmBluetoothAdapterStateRequest request) async =>
      BmBluetoothAdapterState(adapterState: BmAdapterStateEnum.on);

  bool _zustand(DeviceIdentifier id, BmConnectionStateEnum s) {
    _verbindung.add(BmConnectionStateResponse(
        remoteId: id, connectionState: s, disconnectReasonCode: null, disconnectReasonString: null));
    return true;
  }

  @override
  Future<bool> connect(BmConnectRequest request) async => _zustand(request.remoteId, BmConnectionStateEnum.connected);
  @override
  Future<bool> disconnect(BmDisconnectRequest request) async =>
      _zustand(request.remoteId, BmConnectionStateEnum.disconnected);

  @override
  Future<bool> discoverServices(BmDiscoverServicesRequest request) async {
    final dienste = <String, List<BmBluetoothCharacteristic>>{};
    for (final m in merkmale) {
      (dienste[m.dienst] ??= []).add(BmBluetoothCharacteristic(
        remoteId: request.remoteId,
        primaryServiceUuid: null,
        serviceUuid: Guid(m.dienst),
        characteristicUuid: Guid(m.id),
        instanceId: 0,
        descriptors: [],
        properties: BmCharacteristicProperties(
          broadcast: false,
          read: true,
          writeWithoutResponse: false,
          write: m.schreibbar,
          notify: false,
          indicate: false,
          authenticatedSignedWrites: false,
          extendedProperties: false,
          notifyEncryptionRequired: false,
          indicateEncryptionRequired: false,
        ),
      ));
    }
    _dienste.add(BmDiscoverServicesResult(
      remoteId: request.remoteId,
      services: [
        for (final d in dienste.entries)
          BmBluetoothService(
              remoteId: request.remoteId, primaryServiceUuid: null, serviceUuid: Guid(d.key), characteristics: d.value),
      ],
      success: true,
      errorCode: 0,
      errorString: '',
    ));
    return true;
  }

  @override
  Future<bool> writeCharacteristic(BmWriteCharacteristicRequest request) async {
    final id = request.characteristicUuid.str;
    final ok = !lehntAb.contains(id);
    if (ok) (angekommen[id] ??= []).addAll(request.value);
    _geschrieben.add(BmCharacteristicData(
      remoteId: request.remoteId,
      primaryServiceUuid: request.primaryServiceUuid,
      serviceUuid: request.serviceUuid,
      characteristicUuid: request.characteristicUuid,
      instanceId: request.instanceId,
      value: request.value,
      success: ok,
      errorCode: ok ? 0 : 3,
      errorString: ok ? '' : 'GATT_WRITE_NOT_PERMITTED',
    ));
    return true;
  }
}

void main() {
  // flutter_blue_plus haengt sich beim ersten Aufruf an die Plattform, darum
  // eine fuer alle Tests.
  final funk = _Funk();
  final bon = List.generate(50, (i) => i + 1);

  setUpAll(() => FlutterBluePlusPlatform.instance = funk);
  setUp(() {
    funk.angekommen.clear();
    funk.lehntAb = const {};
  });

  Future<KeckPrintResult> drucke(List<_Merkmal> merkmale) async {
    funk.merkmale = merkmale;
    final drucker = KeckPrinter.bluetooth(address: '02:00:00:00:00:01');
    final ergebnis = await drucker.printRawBytes(bon);
    await drucker.dispose();
    return ergebnis;
  }

  test('Android zeigt den beschreibbaren Geraetenamen zuerst: gedruckt wird ueber den Druckdienst', () async {
    final ergebnis = await drucke([_w('1800', '2a00'), _r('1800', '2a01'), _w('1801', '2b29'), _w('18f0', '2af1')]);
    expect(ergebnis.success, isTrue, reason: ergebnis.error);
    expect(funk.angekommen, {'2af1': bon});
  });

  for (final dienst in ['1800', '1801', '180a', '180f', '1812', 'fe59']) {
    test('Standarddienst $dienst ist nie ein Druckkanal', () async {
      await drucke([_w(dienst, 'abc1'), _w('ff00', 'ff02')]);
      expect(funk.angekommen, {'ff02': bon});
    });
  }

  test('sonst bleibt die Reihenfolge des Geraets: wer heute druckt, behaelt seinen Kanal', () async {
    await drucke([
      _r('ff00', 'ff01'),
      _w('e7810a71-73ae-499d-8c15-faa9aef0c3f2', 'bef8d6c9-9c21-4c9e-b632-bd58c1009f9f'),
      _w('18f0', '2af1'),
    ]);
    expect(funk.angekommen, {'bef8d6c9-9c21-4c9e-b632-bd58c1009f9f': bon});
  });

  test('lehnt der erste Druckkanal ab, kommt der naechste an die Reihe', () async {
    funk.lehntAb = {'ff02'};
    await drucke([_w('ff00', 'ff02'), _w('18f0', '2af1')]);
    expect(funk.angekommen, {'2af1': bon});
  });

  test('nur Standarddienste beschreibbar: ein Fehler statt „gesendet“', () async {
    final ergebnis = await drucke([_w('1800', '2a00'), _w('1801', '2b29')]);
    expect(ergebnis.success, isFalse);
    expect(ergebnis.error, contains('Charakteristikum'));
    expect(funk.angekommen, isEmpty);
  });
}
