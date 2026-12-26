import 'package:pantry/pantry.dart';

Future<void> wide(Pantry pantry) async {
  // #region wide
  final jar = await pantry.take('plum jam');
  final url = 'https://pantry.example/jars'; // no comment in the string
  /* a block comment alone is no code */ // so this one follows none
  // this comment line is longer than the eighty columns that a sample line has!!!!
  // #endregion
}

Future<void> eighty(Pantry pantry) async {
  // #region eighty
  // this comment line is as long as the eighty columns that a sample line can be!
  // #endregion
}

Future<void> free(Pantry pantry) async {
  // #region free
  await pantry.open(); // first
  // #endregion
}
