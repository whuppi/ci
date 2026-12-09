import 'dart:ffi';

final DynamicLibrary _process = DynamicLibrary.process();

/// Flushes a descriptor.
final int Function(int) fsync = _process
    .lookupFunction<Int Function(Int), int Function(int)>('fsync');

/// The address of `close`.
final Pointer<NativeFunction<Int Function(Int)>> closeAddress = _process
    .lookup('close');
