// #region open
import 'package:pantry/pantry.dart';

// #endregion

Future<Pantry> open() async {
  // #region open
  final pantry = Pantry();
  print(pantry); // #hide
  await pantry.open();
  // #endregion open
  return pantry;
}
