import 'package:en_check/widgets/bouton_personne_suivante.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('le bouton est absent quand l’option est désactivée',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertDialog(
            actions: [
              BoutonPersonneSuivante(
                actif: false,
                onRetourAuPointage: () {},
              ),
            ],
          ),
        ),
      ),
    );

    expect(find.text('Personne suivante'), findsNothing);
    expect(find.byKey(const Key('pointage-personne-suivante')), findsNothing);
  });

  testWidgets('le bouton ferme le résultat et revient au pointage',
      (tester) async {
    var page = 'Résultat du pointage';
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(child: Text(page)),
            floatingActionButton: FloatingActionButton(
              key: const Key('ouvrir-resultat'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => AlertDialog(
                  actions: [
                    BoutonPersonneSuivante(
                      actif: true,
                      onRetourAuPointage: () => setState(
                        () => page = 'Identification du pointage',
                      ),
                    ),
                  ],
                ),
              ),
              child: const Icon(Icons.check),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('ouvrir-resultat')));
    await tester.pumpAndSettle();
    expect(find.text('Personne suivante'), findsOneWidget);

    await tester.tap(find.byKey(const Key('pointage-personne-suivante')));
    await tester.pumpAndSettle();

    expect(find.text('Identification du pointage'), findsOneWidget);
    expect(find.text('Personne suivante'), findsNothing);
  });
}
