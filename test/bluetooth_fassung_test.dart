// Waechter: `flutter_blue_plus` bleibt auf 1.36.8.
//
// 1.36.8 und die Unterpakete unten stehen unter BSD-3; ab 2.0.0 gilt eine
// andere Lizenz. Ein Wechsel ist eine Entscheidung, kein Nebeneffekt von
// `flutter pub upgrade`. Die Typen der
// Bibliothek gehoeren ausserdem nicht in die oeffentliche Oberflaeche, sonst
// kostete jeder spaetere Wechsel wieder eine Hauptversion.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import 'helpers/oeffentliche_api.dart';

const _frei = {
  'flutter_blue_plus': '1.36.8',
  'flutter_blue_plus_android': '7.0.4',
  'flutter_blue_plus_darwin': '7.0.3',
  'flutter_blue_plus_linux': '7.0.3',
  'flutter_blue_plus_platform_interface': '7.0.0',
  'flutter_blue_plus_web': '7.0.2',
};

void main() {
  test('pubspec verlangt genau die freie Fassung', () {
    final pubspec = loadYaml(File('pubspec.yaml').readAsStringSync()) as YamlMap;
    expect((pubspec['dependencies'] as YamlMap)['flutter_blue_plus'], _frei['flutter_blue_plus']);
    expect((pubspec['dev_dependencies'] as YamlMap)['flutter_blue_plus_platform_interface'],
        _frei['flutter_blue_plus_platform_interface']);
  });

  test('aufgeloest sind nur freie Fassungen', () {
    final datei = File('pubspec.lock');
    expect(datei.existsSync(), isTrue, reason: 'erst `flutter pub get`');
    final pakete = (loadYaml(datei.readAsStringSync()) as YamlMap)['packages'] as YamlMap;
    final aufgeloest = {
      for (final e in pakete.entries)
        if ('${e.key}'.startsWith('flutter_blue_plus')) '${e.key}': '${(e.value as YamlMap)['version']}',
    };
    expect(aufgeloest, _frei);
  });

  test('die oeffentliche Oberflaeche reicht nichts aus der Bibliothek weiter', () {
    final namen = {for (final n in oeffentlicheApi(Directory('lib'))) n.name};
    expect(namen, contains('initBluetoothPrinter'), reason: 'der Leser findet den Bluetooth-Teil');
    expect(namen.intersection({'devicePrinter', 'writeToBluetoothDevice'}), isEmpty);
  });
}
