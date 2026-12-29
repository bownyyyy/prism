import 'dart:ffi';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:ffi/ffi.dart';
import 'package:prism_client/platform/vault_key_bridge.dart';

/// Test-only direct CurrentUser DPAPI implementation. The application bridge
/// will be supplied by the native runner in Phase 5.
final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> bytes;
}

typedef _CryptNative =
    Int32 Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      Uint32,
      Pointer<_Blob>,
    );
typedef _Crypt =
    int Function(
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<_Blob>,
      Pointer<Void>,
      Pointer<Void>,
      int,
      Pointer<_Blob>,
    );

Uint8List _dpapi(String method, Uint8List bytes, Uint8List entropy) {
  final crypt = DynamicLibrary.open('crypt32.dll').lookupFunction<_CryptNative, _Crypt>(method);
  final free = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Pointer<Void> Function(Pointer<Void>), Pointer<Void> Function(Pointer<Void>)>(
        'LocalFree',
      );
  return using((arena) {
    Pointer<_Blob> blob(Uint8List input) {
      final b = arena<_Blob>();
      b.ref.size = input.length;
      b.ref.bytes = arena<Uint8>(input.length);
      b.ref.bytes.asTypedList(input.length).setAll(0, input);
      return b;
    }

    final source = blob(bytes), optionalEntropy = blob(entropy), output = arena<_Blob>();
    try {
      if (crypt(source, nullptr, optionalEntropy, nullptr, nullptr, 1, output) == 0) {
        throw StateError('DPAPI could not authenticate test data');
      }
      return Uint8List.fromList(output.ref.bytes.asTypedList(output.ref.size));
    } finally {
      source.ref.bytes.asTypedList(source.ref.size).fillRange(0, source.ref.size, 0);
      if (output.ref.bytes != nullptr) {
        output.ref.bytes.asTypedList(output.ref.size).fillRange(0, output.ref.size, 0);
        free(output.ref.bytes.cast<Void>());
      }
    }
  });
}

final class FixtureKeys implements VaultKeyBridge {
  FixtureKeys(this.master);
  final Uint8List master;
  Uint8List? androidSeal;
  Uint8List? androidWrapping;
  bool disabled = false;
  int decryptions = 0;
  @override
  Future<Uint8List> getOrCreateMasterKey(String alias) async => Uint8List.fromList(master);
  @override
  Future<Uint8List> protect(Uint8List bytes, Uint8List entropy) async =>
      _dpapi('CryptProtectData', bytes, entropy);
  @override
  Future<Uint8List> unprotect(Uint8List payload, Uint8List entropy) async {
    if (disabled) throw StateError('Disabled');
    decryptions++;
    return _dpapi('CryptUnprotectData', payload, entropy);
  }

  @override
  Future<Uint8List> unwrapLegacyKey() async {
    if (disabled) throw StateError('Disabled');
    decryptions++;
    final box = SecretBox.fromConcatenation(androidSeal!, nonceLength: 12, macLength: 16);
    final plain = await AesGcm.with256bits().decrypt(
      box,
      secretKey: SecretKey(androidWrapping!),
      aad: 'prism.generation.local.v1'.codeUnits,
    );
    return Uint8List.fromList(plain);
  }
}
