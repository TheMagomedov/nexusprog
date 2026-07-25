export 'internet_check_stub.dart'
    if (dart.library.html) 'internet_check_web.dart'
    if (dart.library.io) 'internet_check_io.dart';
