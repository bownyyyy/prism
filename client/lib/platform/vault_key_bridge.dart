import 'dart:typed_data';

/// Returned key/plaintext buffers transfer ownership to the caller. Native
/// implementations must never create a new legacy key if unwrapping fails.
abstract interface class VaultKeyBridge {
  Future<Uint8List> getOrCreateMasterKey(String alias);
  Future<Uint8List> protect(Uint8List bytes, Uint8List entropy);
  Future<Uint8List> unprotect(Uint8List payload, Uint8List entropy);

  /// Unwrap SharedPreferences("seal")["key"] with AndroidKeyStore alias and
  /// AAD "prism.generation.local.v1", IV[0..12), 128-bit GCM tag.
  Future<Uint8List> unwrapLegacyKey();
}
