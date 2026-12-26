void broken() {
  // #region
  print('no name');
  // #endregion

  // #region twice
  // #region twice
  print('opened twice');
  // #endregion
  // #endregion

  // #endregion
  // #endregion other

  // #region never_closed
  print('never closed');
}
