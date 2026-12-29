import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

// Current-user protection, shared with the Phase 1 migration fixtures.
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

Uint8List windowsSeal(Uint8List bytes, Uint8List entropy, {required bool open}) {
  final method = open ? 'CryptUnprotectData' : 'CryptProtectData';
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
        throw StateError('DPAPI could not open the protected key');
      }
      return Uint8List.fromList(output.ref.bytes.asTypedList(output.ref.size));
    } finally {
      source.ref.bytes.asTypedList(source.ref.size).fillRange(0, source.ref.size, 0);
      optionalEntropy.ref.bytes
          .asTypedList(optionalEntropy.ref.size)
          .fillRange(0, optionalEntropy.ref.size, 0);
      if (output.ref.bytes != nullptr) {
        output.ref.bytes.asTypedList(output.ref.size).fillRange(0, output.ref.size, 0);
        free(output.ref.bytes.cast<Void>());
      }
    }
  });
}
