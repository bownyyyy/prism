enum WindowIntent {
  open,
  capture,
  voice,
  lock,
  unlock,
  exit,
  flush,
  cornerHidden,
  cornerShown,
  timeChanged,
}

abstract interface class WindowBridge {
  Stream<WindowIntent> get intents;
  Future<void> minimize();
  Future<void> toggleMaximize();
  Future<void> startDrag();
  Future<void> close();
  Future<bool> isMaximized();
  Future<void> setPrivacyPreview(bool enabled);
  Future<void> setTrayEnabled(bool enabled);
}
