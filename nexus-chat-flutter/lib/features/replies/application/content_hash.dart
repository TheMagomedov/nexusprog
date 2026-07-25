import 'dart:convert';

import 'package:crypto/crypto.dart';

/// Canonical message-content hash used by quote snapshots and reconciliation.
String sha256ContentHash(String text) =>
    sha256.convert(utf8.encode(text)).toString();
