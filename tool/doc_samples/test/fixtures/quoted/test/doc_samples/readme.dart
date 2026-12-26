import 'package:pantry/pantry.dart';

Future<void> open(Pantry pantry) async {
  // #region open
  await pantry.open();
  // #endregion
}

Future<void> guide(Pantry pantry) async {
  // #region guide
  await pantry.put('plum jam');
  // #endregion
}

Future<void> old(Pantry pantry) async {
  // #region old_copy
  await pantry.copy('plum jam');
  // #endregion
}
