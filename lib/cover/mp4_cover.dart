import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'cover_types.dart';
import 'in_place_edit.dart';

class _Box {
  _Box(this.type, this.offset, this.headerLen, this.size, {this.sizeWasZero = false});
  final String type;
  final int offset;
  final int headerLen;
  final int size; // total size including the header
  final bool sizeWasZero;
  int get end => offset + size;
  int get payloadStart => offset + headerLen;
}

int _u32(Uint8List b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

int _u64(Uint8List b, int o) => (_u32(b, o) << 32) | _u32(b, o + 4);

Uint8List _be32(int v) =>
    Uint8List.fromList([(v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF, v & 0xFF]);

Uint8List _box(String type, List<List<int>> parts) {
  var len = 8;
  for (final p in parts) {
    len += p.length;
  }
  if (len > 0xFFFFFFFF) throw CoverException('Metadata section is too large.');
  final bb = BytesBuilder(copy: false)
    ..add(_be32(len))
    ..add(latin1.encode(type));
  for (final p in parts) {
    bb.add(p);
  }
  return bb.toBytes();
}

Future<List<_Box>> _scanTopLevel(RandomAccessFile raf, int fileLen) async {
  final out = <_Box>[];
  var off = 0;
  while (off < fileLen) {
    if (fileLen - off < 8) throw CoverException('The MP4 file has trailing bytes that are not a valid atom; not touching it.');
    final h = await readAt(raf, off, fileLen - off < 16 ? 8 : 16);
    var size = _u32(h, 0);
    final type = latin1.decode(h.sublist(4, 8));
    var headerLen = 8;
    var zero = false;
    if (size == 1) {
      if (h.length < 16) throw CoverException('Corrupt MP4 atom header.');
      size = _u64(h, 8);
      headerLen = 16;
    } else if (size == 0) {
      size = fileLen - off;
      zero = true;
    }
    if (size < headerLen || off + size > fileLen) {
      throw CoverException('The MP4 file looks truncated or corrupt; not touching it.');
    }
    out.add(_Box(type, off, headerLen, size, sizeWasZero: zero));
    off += size;
  }
  return out;
}

List<_Box> _children(Uint8List data, int start, int end) {
  final out = <_Box>[];
  var off = start;
  while (off + 8 <= end) {
    var size = _u32(data, off);
    final type = latin1.decode(data.sublist(off + 4, off + 8));
    var headerLen = 8;
    if (size == 1) {
      if (off + 16 > end) break;
      size = _u64(data, off + 8);
      headerLen = 16;
    } else if (size == 0) {
      size = end - off;
    }
    if (size < headerLen || off + size > end) {
      throw CoverException('Corrupt atom inside the MP4 metadata; not touching it.');
    }
    out.add(_Box(type, off, headerLen, size));
    off += size;
  }
  return out;
}

_Box? _find(List<_Box> boxes, String type) {
  for (final b in boxes) {
    if (b.type == type) return b;
  }
  return null;
}

/// `meta` is a full box (4 extra header bytes) in MP4 but a plain box in some
/// QuickTime-style files. Returns the offset of its first child.
int _metaChildrenStart(Uint8List d, _Box meta) {
  final p = meta.payloadStart;
  if (p + 12 <= meta.end) {
    final plainFirst = latin1.decode(d.sublist(p + 4, p + 8));
    if (plainFirst == 'hdlr') return p;
  }
  return p + 4;
}

class _Moov {
  _Moov(this.top, this.box, this.data);
  final List<_Box> top;
  final _Box box;
  final Uint8List data; // the complete moov atom
}

Future<_Moov> _loadMoov(RandomAccessFile raf) async {
  final fileLen = await raf.length();
  final top = await _scanTopLevel(raf, fileLen);
  if (top.isEmpty || top.first.type != 'ftyp') throw CoverException('Not an MP4 file.');
  if (top.any((b) => b.type == 'moof')) {
    throw CoverException('Fragmented MP4 files are not supported for cover embedding.');
  }
  final moovs = top.where((b) => b.type == 'moov').toList();
  if (moovs.length != 1) throw CoverException('Expected exactly one moov atom; not touching this file.');
  final moov = moovs.first;
  if (moov.size > 1 << 30) throw CoverException('The MP4 index is unexpectedly large.');
  final data = await readAt(raf, moov.offset, moov.size);
  if (data.length != moov.size) throw CoverException('Could not read the MP4 index.');
  return _Moov(top, moov, data);
}

class _IlstPath {
  _Box? udta;
  _Box? meta;
  int metaChildrenStart = 0;
  _Box? ilst;
  _Box? covr;
}

_IlstPath _locate(Uint8List d, int moovHeaderLen) {
  final p = _IlstPath();
  final moovKids = _children(d, moovHeaderLen, d.length);
  if (_find(moovKids, 'mvex') != null) {
    throw CoverException('Fragmented MP4 files are not supported for cover embedding.');
  }
  p.udta = _find(moovKids, 'udta');
  if (p.udta == null) return p;
  p.meta = _find(_children(d, p.udta!.payloadStart, p.udta!.end), 'meta');
  if (p.meta == null) return p;
  p.metaChildrenStart = _metaChildrenStart(d, p.meta!);
  final metaKids = _children(d, p.metaChildrenStart, p.meta!.end);
  final hdlr = _find(metaKids, 'hdlr');
  if (hdlr != null && hdlr.size >= 8 + 12) {
    final handler = latin1.decode(d.sublist(hdlr.payloadStart + 8, hdlr.payloadStart + 12));
    if (handler != 'mdir') {
      throw CoverException('This file uses a metadata layout ($handler) that is not supported.');
    }
  }
  p.ilst = _find(metaKids, 'ilst');
  if (p.ilst == null) return p;
  p.covr = _find(_children(d, p.ilst!.payloadStart, p.ilst!.end), 'covr');
  return p;
}

Future<ExistingCover?> readMp4Cover(String path) async {
  final raf = await File(path).open();
  try {
    final m = await _loadMoov(raf);
    final p = _locate(m.data, m.box.headerLen);
    final covr = p.covr;
    if (covr == null) return null;
    final dataBox = _find(_children(m.data, covr.payloadStart, covr.end), 'data');
    if (dataBox == null || dataBox.size < 16) return null;
    final kind = _u32(m.data, dataBox.payloadStart);
    final bytes = Uint8List.fromList(m.data.sublist(dataBox.payloadStart + 8, dataBox.end));
    return ExistingCover(bytes, kind == 14 ? 'image/png' : 'image/jpeg', 'covr');
  } finally {
    await raf.close();
  }
}

/// Rebuilds [parent] (a box inside [d]) with [replace] swapped for
/// [replacement], or [replacement] appended when [replace] is null.
/// [childrenStart] is where the parent's child boxes begin.
Uint8List _rebuild(Uint8List d, _Box parent, int childrenStart, _Box? replace, Uint8List replacement) {
  final parts = <List<int>>[d.sublist(parent.payloadStart, childrenStart)];
  if (replace == null) {
    parts.add(d.sublist(childrenStart, parent.end));
    parts.add(replacement);
  } else {
    parts.add(d.sublist(childrenStart, replace.offset));
    parts.add(replacement);
    parts.add(d.sublist(replace.end, parent.end));
  }
  return _box(parent.type, parts);
}

Future<InPlaceEdit> planMp4Cover(String path, Uint8List jpeg) async {
  final raf = await File(path).open();
  late _Moov m;
  late int fileLen;
  try {
    fileLen = await raf.length();
    m = await _loadMoov(raf);
  } finally {
    await raf.close();
  }
  final d = m.data;
  final p = _locate(d, m.box.headerLen);

  final covr = _box('covr', [
    _box('data', [_be32(13), _be32(0), jpeg]), // 13 = JPEG
  ]);

  final Uint8List ilst = p.ilst == null
      ? _box('ilst', [covr])
      : _rebuild(d, p.ilst!, p.ilst!.payloadStart, p.covr, covr);

  final Uint8List meta;
  if (p.meta == null) {
    final hdlr = _box('hdlr', [
      _be32(0), // version + flags
      _be32(0), // predefined
      latin1.encode('mdir'),
      latin1.encode('appl'),
      _be32(0),
      _be32(0),
      [0], // empty name
    ]);
    meta = _box('meta', [_be32(0), hdlr, ilst]);
  } else {
    meta = _rebuild(d, p.meta!, p.metaChildrenStart, p.ilst, ilst);
  }

  final Uint8List udta = p.udta == null
      ? _box('udta', [meta])
      : _rebuild(d, p.udta!, p.udta!.payloadStart, p.meta, meta);

  final moovAsBox = _Box('moov', 0, m.box.headerLen, d.length);
  final newMoov = _rebuild(d, moovAsBox, m.box.headerLen, p.udta, udta);

  final patches = <Patch>[];
  final last = m.top.last;
  if (last.sizeWasZero) {
    // The last atom runs "to the end of the file"; give it an explicit size
    // so the appended moov is not swallowed by it.
    if (last.size > 0xFFFFFFFF) {
      throw CoverException('The last atom has an open-ended size above 4 GB; cannot append safely.');
    }
    patches.add(Patch(last.offset, _be32(last.size)));
  }
  // Retire the old moov by renaming it to "free". Sample offsets stay valid
  // because no media data moves.
  patches.add(Patch(m.box.offset + 4, Uint8List.fromList(latin1.encode('free'))));

  return InPlaceEdit(originalLength: fileLen, append: newMoov, patches: patches);
}
