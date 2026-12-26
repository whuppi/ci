import 'package:pantry/pantry.dart';

Future<void> copy(Pantry pantry) async {
  // #region copy
  await pantry.copy('plum jam', to: 'cellar');
  // done
  // #endregion
}
