import 'dart:typed_data';

class CoverException implements Exception {
  CoverException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ExistingCover {
  ExistingCover(this.bytes, this.mime, this.name);
  final Uint8List bytes;
  final String mime;
  final String name;
}

/// [asf] is WMV/ASF: its cover is written by making a new copy of the file
/// (see asf_cover.dart), not in place.
enum ContainerKind { matroska, mp4, asf, unsupported }

class ContainerInfo {
  ContainerInfo(this.kind, [this.reason, this.formatName]);
  final ContainerKind kind;

  /// Why a cover cannot be embedded; set when [kind] is unsupported.
  final String? reason;

  /// Name of a container format that has no place for a cover (e.g. "WMV"),
  /// so a UI can phrase the reason in its own language.
  final String? formatName;
}
