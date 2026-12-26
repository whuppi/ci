import 'package:pantry/pantry.dart';

Future<void> open(Pantry pantry) async {
  // #region open
  await pantry.open();
  // #endregion
}

Future<void> put(Pantry pantry) async {
  // #region put
  await pantry.put('plum jam');
  // #endregion
}
