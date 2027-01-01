enum TerminalMouseButton {
  left(id: 0),

  middle(id: 1),

  right(id: 2),

  // Atölye: 64–67. Bit 2 (4) Shift demektir; 68 "Shift+tekerlek" olurdu.
  wheelUp(id: 64, isWheel: true),

  wheelDown(id: 65, isWheel: true),

  wheelLeft(id: 66, isWheel: true),

  wheelRight(id: 67, isWheel: true),
  ;

  /// The id that is used to report a button press or release to the terminal.
  ///
  /// Buttons 4-7 (the wheel) are reported as 64 + (button - 4).
  final int id;

  /// Whether this button is a mouse wheel button.
  final bool isWheel;

  const TerminalMouseButton({required this.id, this.isWheel = false});
}
