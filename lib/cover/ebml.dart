import 'dart:typed_data';

/// Minimal EBML helpers: just enough to read and write Matroska level-1
/// elements, seek heads and attachments.
class EbmlHeader {
  EbmlHeader(this.id, this.size, this.idLen, this.sizeLen);

  /// Element ID including its length marker bits (e.g. 0x1A45DFA3).
  final int id;

  /// Payload size, or -1 when the element has an unknown size.
  final int size;
  final int idLen;
  final int sizeLen;

  int get headerLen => idLen + sizeLen;
}

/// Parses an element header at [off]. Returns null when the bytes are not a
/// valid header or [b] is too short.
EbmlHeader? parseEbmlHeader(Uint8List b, int off) {
  if (off >= b.length) return null;
  final first = b[off];
  var idLen = 1;
  var mask = 0x80;
  while (idLen <= 4 && (first & mask) == 0) {
    idLen++;
    mask >>= 1;
  }
  if (idLen > 4 || off + idLen >= b.length) return null;
  var id = 0;
  for (var i = 0; i < idLen; i++) {
    id = (id << 8) | b[off + i];
  }
  final sOff = off + idLen;
  final sFirst = b[sOff];
  var sizeLen = 1;
  mask = 0x80;
  while (sizeLen <= 8 && (sFirst & mask) == 0) {
    sizeLen++;
    mask >>= 1;
  }
  if (sizeLen > 8 || sOff + sizeLen > b.length) return null;
  var size = sFirst & (mask - 1);
  var allOnes = size == mask - 1;
  for (var i = 1; i < sizeLen; i++) {
    final v = b[sOff + i];
    if (v != 0xFF) allOnes = false;
    size = (size << 8) | v;
  }
  return EbmlHeader(id, allOnes ? -1 : size, idLen, sizeLen);
}

Uint8List encodeEbmlId(int id) {
  final len = id > 0xFFFFFF
      ? 4
      : id > 0xFFFF
          ? 3
          : id > 0xFF
              ? 2
              : 1;
  final out = Uint8List(len);
  for (var i = 0; i < len; i++) {
    out[i] = (id >> (8 * (len - 1 - i))) & 0xFF;
  }
  return out;
}

/// Largest size value that fits in a size field of [len] bytes (the all-ones
/// pattern is reserved for "unknown").
int maxEbmlSize(int len) => (1 << (7 * len)) - 2;

int minEbmlSizeLen(int size) {
  for (var len = 1; len <= 8; len++) {
    if (size <= maxEbmlSize(len)) return len;
  }
  throw ArgumentError('size too large: $size');
}

Uint8List encodeEbmlSize(int size, [int? len]) {
  final l = len ?? minEbmlSizeLen(size);
  if (size > maxEbmlSize(l)) throw ArgumentError('size $size needs more than $l bytes');
  final out = Uint8List(l);
  var v = size;
  for (var i = l - 1; i >= 0; i--) {
    out[i] = v & 0xFF;
    v >>= 8;
  }
  out[0] |= 1 << (8 - l);
  return out;
}

Uint8List ebmlUint(int v) {
  var len = 1;
  while (len < 8 && (v >> (8 * len)) != 0) {
    len++;
  }
  final out = Uint8List(len);
  for (var i = 0; i < len; i++) {
    out[i] = (v >> (8 * (len - 1 - i))) & 0xFF;
  }
  return out;
}

int readEbmlUint(Uint8List b, int off, int len) {
  var v = 0;
  for (var i = 0; i < len; i++) {
    v = (v << 8) | b[off + i];
  }
  return v;
}

Uint8List ebmlElement(int id, List<int> payload, {int? sizeLen}) {
  final bb = BytesBuilder(copy: false)
    ..add(encodeEbmlId(id))
    ..add(encodeEbmlSize(payload.length, sizeLen))
    ..add(payload);
  return bb.toBytes();
}

/// A Void element occupying exactly [total] bytes (total >= 2).
Uint8List ebmlVoid(int total) {
  if (total < 2) throw ArgumentError('void needs at least 2 bytes');
  final sizeLen = total - 1 < 8 ? (total >= 9 ? 8 : 1) : 8;
  final out = Uint8List(total);
  out[0] = 0xEC;
  out.setRange(1, 1 + sizeLen, encodeEbmlSize(total - 1 - sizeLen, sizeLen));
  return out;
}

/// Only the header of a Void element that spans [total] bytes; used to turn an
/// existing element into a Void without rewriting its payload.
Uint8List ebmlVoidHeader(int total) {
  if (total < 9) throw ArgumentError('element too small to void in place');
  final out = Uint8List(9);
  out[0] = 0xEC;
  out.setRange(1, 9, encodeEbmlSize(total - 9, 8));
  return out;
}
