import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';

import '../../services/keck_printer.dart' show BluetoothTransport;
import '../../services/printer_service.dart' show KeckPrinterService;

/// Bluetooth-Dienste, die nie ein Druckkanal sind, auch wenn man dort schreiben
/// kann: Geraetename (1800), Bluetooth-Verwaltung (1801), Geraeteinfo (180A),
/// Ladestand (180F), Tastatur (1812), Firmware-Update (FE59).
///
/// Gemessen: ein Bondrucker zeigt unter Android den Geraetenamen 2A00 als
/// erstes beschreibbares Merkmal und bestaetigt jedes Paket. Der Bon galt als
/// gesendet, Papier kam keines. iOS blendet 1800 und 1801 aus. 18F0 gehoert
/// nicht hierher, das ist bei vielen Druckern der Druckdienst.
final Set<Guid> _neverPrintServices = {
  for (final id in const ['1800', '1801', '180a', '180f', '1812', 'fe59']) Guid(id),
};

/// Schreibt einen fertigen Byte-Strom an ein konkretes [device] — die
/// geraeteverifizierte Sendelogik (MTU-Aushandlung, Discover, Chunking,
/// Flow-Control/Pacing) an einer Stelle.
///
/// Ausgelagert aus `KeckPrinterService._sendToBluetoothPrinter`, damit sowohl
/// der statische, globale Pfad ([KeckPrinterService.printReceiptBluetooth]) als
/// auch die transport-basierte [BluetoothTransport] dieselbe, in der Praxis
/// bewaehrte Logik nutzen — verhaltensgleich, nur unabhaengig vom globalen
/// [KeckPrinterService._devicePrinter].
///
/// Gedruckt wird ueber das erste beschreibbare Merkmal in der Reihenfolge des
/// Geraets, ausser es gehoert zu einem Dienst aus [_neverPrintServices].
///
/// Wirft, wenn kein schreibbares Charakteristikum gefunden wird.
Future<void> writeToBluetoothDevice(BluetoothDevice device, List<int> data) async {
  // Groessere MTU aushandeln, wo unterstuetzt (Android); sonst aktuellen Wert nehmen.
  int mtu;
  try {
    mtu = await device.requestMtu(512);
  } catch (_) {
    mtu = device.mtuNow;
  }
  final int chunkSize = (mtu - 3).clamp(20, 182).toInt();

  final List<BluetoothService> services = await device.discoverServices();

  for (final service in services) {
    if (_neverPrintServices.contains(service.serviceUuid)) continue;
    for (final characteristic in service.characteristics) {
      final bool canWrite = characteristic.properties.write;
      final bool canWriteNoResp = characteristic.properties.writeWithoutResponse;
      if (!canWrite && !canWriteNoResp) continue;

      // Kernproblem war fehlendes Flow-Control: grosse Raster (QR/Logo) wurden mit
      // withoutResponse ohne Backpressure rausgeblasen -> der Drucker-Puffer laeuft
      // ueber -> Zeichensalat + Abbruch. Loesung: write-with-response (wartet aufs
      // ACK = Backpressure) wo moeglich, sonst withoutResponse mit Pacing.
      final bool withoutResponse = !canWrite;
      try {
        for (int i = 0; i < data.length; i += chunkSize) {
          final int end = (i + chunkSize < data.length) ? i + chunkSize : data.length;
          await characteristic.write(data.sublist(i, end), withoutResponse: withoutResponse);
          if (withoutResponse) {
            await Future.delayed(const Duration(milliseconds: 20));
          }
        }
        return; // erfolgreich gesendet
      } catch (e) {
        if (kDebugMode) {
          print("Fehler beim Senden an ${characteristic.uuid}: $e");
        }
      }
    }
  }

  throw Exception("Kein geeignetes Bluetooth-Charakteristikum zum Schreiben gefunden.");
}
