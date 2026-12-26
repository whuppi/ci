import 'package:pantry/pantry.dart';

Future<void> called(Pantry pantry) async {}

Future<void> onlyInAComment(Pantry pantry) async {}

Future<void> onlyInAString(Pantry pantry) async {}

Future<void> onlyInASample(Pantry pantry) => called(pantry);

class Shelf {
  void aMethodIsNoTopLevelFunction() {}
}
