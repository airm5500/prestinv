// Configuration commune des tests de test/ (chargée automatiquement par flutter test).
//
// Depuis la 4.12.0, la NOUVELLE interface est la valeur par défaut (InterfaceVersion.parDefaut).
// Les tests d'origine (antérieurs à la refonte) vérifient les ÉCRANS D'ORIGINE (lib/screens/…), que
// l'on atteint par les aiguillages HomeScreen / LoginScreen : on les place donc avant chaque test dans
// la situation d'un terminal où l'ancienne interface a été choisie explicitement — situation toujours
// prise en charge, et que ces tests continuent de garantir sans régression. Leurs assertions ne
// changent pas. Les tests de la nouvelle interface l'activent eux-mêmes (activerNouvelleInterface,
// InterfaceVersion.useNew.value = true) ; ceux de l'interrupteur vérifient la valeur par défaut via
// InterfaceVersion.load().
import 'dart:async';

//
// 5.2.0 : les grandes listes reçues du serveur sont décodées dans un isolate (ApiService.
// seuilDecodageHorsInterface). Un isolate n'avance pas dans le temps simulé des tests de widgets : le
// décodage se fait donc sur place dans les tests (même code, même résultat) ; le décodage en isolate est
// vérifié à part (test/performance/inventaire_6800_test.dart, qui remet le seuil).
import 'package:flutter_test/flutter_test.dart';
import 'package:prestinv/api/api_service.dart';
import 'package:prestinv/interface_version.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  setUp(() {
    InterfaceVersion.useNew.value = false;
    ApiService.seuilDecodageHorsInterface = null;
  });
  await testMain();
}
