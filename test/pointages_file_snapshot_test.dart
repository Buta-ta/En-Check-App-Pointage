import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:en_check/services/local_database.dart';

void main() {
  late Directory repertoire;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    repertoire = await Directory.systemTemp.createTemp('encheck-pointages-');
    Hive.init(repertoire.path);
    await Hive.openBox('pointages_pending');
  });

  setUp(() async {
    await Hive.box('pointages_pending').clear();
    final meta = await Hive.openBox('pointages_pending_meta');
    await meta.clear();
    await meta.put('generation', 0);
    await LocalDatabase.definirEtatSynchronisationPointages('synchronise');
  });

  tearDownAll(() async {
    await Hive.close();
    if (await repertoire.exists()) await repertoire.delete(recursive: true);
  });

  test(
    'la génération persiste et change à chaque ajout/retrait, même file vide',
    () async {
      final avant = await LocalDatabase.instantaneFilePointages(enLigne: true);
      expect(avant['etat'], 'synchronise');
      expect(avant['enAttente'], 0);
      expect(avant['generation'], 0);

      final id = await LocalDatabase.sauvegarderPointagePending(
        employeeId: 'employee-test',
        enterpriseId: 'enterprise-test',
        checkType: 'in',
      );
      final apresAjout = await LocalDatabase.instantaneFilePointages(
        enLigne: true,
      );
      expect(apresAjout['instance'], avant['instance']);
      expect(apresAjout['generation'], 1);
      expect(apresAjout['enAttente'], 1);
      expect(apresAjout['etat'], 'inconnu');

      await LocalDatabase.definirEtatSynchronisationPointages('synchronise');
      await LocalDatabase.supprimerPointagePending(id);
      final apresRetrait = await LocalDatabase.instantaneFilePointages(
        enLigne: true,
      );
      expect(apresRetrait['instance'], avant['instance']);
      expect(apresRetrait['generation'], 2);
      expect(apresRetrait['enAttente'], 0);
      expect(apresRetrait['etat'], 'inconnu');
    },
  );

  test(
    'les doublons de suppression ne changent pas artificiellement la génération',
    () async {
      await LocalDatabase.supprimerPointagePending(987654);
      final snapshot = await LocalDatabase.instantaneFilePointages(
        enLigne: true,
      );
      expect(snapshot['generation'], 0);
      expect(snapshot['enAttente'], 0);
    },
  );
}
