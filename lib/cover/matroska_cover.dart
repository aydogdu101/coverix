import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'cover_types.dart';
import 'ebml.dart';
import 'in_place_edit.dart';

const _idEbml = 0x1A45DFA3;
const _idDocType = 0x4282;
const _idSegment = 0x18538067;
const _idSeekHead = 0x114D9B74;
const _idSeek = 0x4DBB;
const _idSeekId = 0x53AB;
const _idSeekPosition = 0x53AC;
const _idVoid = 0xEC;
const _idCluster = 0x1F43B675;
const _idAttachments = 0x1941A469;
const _idAttachedFile = 0x61A7;
const _idFileName = 0x466E;
const _idFileMimeType = 0x4660;
const _idFileData = 0x465C;
const _idFileUid = 0x46AE;

const _knownLevel1 = {
  _idSeekHead,
  _idVoid,
  _idCluster,
  _idAttachments,
  0x1549A966, // Info
  0x1654AE6B, // Tracks
  0x1C53BB6B, // Cues
  0x1043A770, // Chapters
  0x1254C367, // Tags
};

final _coverName = RegExp(r'^(small_)?cover(_land)?\.(jpe?g|png)$', caseSensitive: false);

class _Element {
  _Element(this.id, this.offset, this.headerLen, this.size);
  final int id;
  final int offset;
  final int headerLen;
  final int size;
  int get end => offset + headerLen + size;
  int get total => headerLen + size;
}

class _SeekEntry {
  _SeekEntry(this.id, this.position);
  final int id;
  int position; // relative to the start of the segment payload
}

class _Attached {
  _Attached(this.raw, this.name, this.mime, this.data);
  final Uint8List raw; // the complete AttachedFile element
  final String name;
  final String mime;
  final Uint8List data;
}

class _Layout {
  late int fileLen;
  late int segSizeOffset;
  late int segSizeLen;
  late int segSize; // -1 when unknown
  late int segDataStart;
  _Element? seekHead;
  _Element? voidAfterSeekHead;
  List<_SeekEntry> seeks = [];
  bool attachmentsInSecondarySeekHead = false;
  _Element? attachments;
  List<_Attached> files = [];
}

Future<_Element?> _headerAt(RandomAccessFile raf, int offset, int fileLen) async {
  if (offset >= fileLen) return null;
  final buf = await readAt(raf, offset, min(12, fileLen - offset));
  final h = parseEbmlHeader(buf, 0);
  if (h == null) return null;
  return _Element(h.id, offset, h.headerLen, h.size);
}

List<_SeekEntry> _parseSeekHead(Uint8List payload) {
  final out = <_SeekEntry>[];
  var off = 0;
  while (off < payload.length) {
    final h = parseEbmlHeader(payload, off);
    if (h == null || h.size < 0) break;
    final start = off + h.headerLen;
    final end = start + h.size;
    if (end > payload.length) break;
    if (h.id == _idSeek) {
      int? id;
      int? pos;
      var o = start;
      while (o < end) {
        final c = parseEbmlHeader(payload, o);
        if (c == null || c.size < 0) break;
        final cs = o + c.headerLen;
        if (cs + c.size > end) break;
        if (c.id == _idSeekId) id = readEbmlUint(payload, cs, c.size);
        if (c.id == _idSeekPosition) pos = readEbmlUint(payload, cs, c.size);
        o = cs + c.size;
      }
      if (id != null && pos != null) out.add(_SeekEntry(id, pos));
    }
    off = end;
  }
  return out;
}

List<_Attached> _parseAttachments(Uint8List payload) {
  final out = <_Attached>[];
  var off = 0;
  while (off < payload.length) {
    final h = parseEbmlHeader(payload, off);
    if (h == null || h.size < 0) break;
    final start = off + h.headerLen;
    final end = start + h.size;
    if (end > payload.length) break;
    if (h.id == _idAttachedFile) {
      var name = '';
      var mime = '';
      var data = Uint8List(0);
      var o = start;
      while (o < end) {
        final c = parseEbmlHeader(payload, o);
        if (c == null || c.size < 0) break;
        final cs = o + c.headerLen;
        if (cs + c.size > end) break;
        if (c.id == _idFileName) {
          name = utf8.decode(payload.sublist(cs, cs + c.size), allowMalformed: true);
        } else if (c.id == _idFileMimeType) {
          mime = latin1.decode(payload.sublist(cs, cs + c.size));
        } else if (c.id == _idFileData) {
          data = Uint8List.sublistView(payload, cs, cs + c.size);
        }
        o = cs + c.size;
      }
      out.add(_Attached(Uint8List.sublistView(payload, off, end), name, mime, data));
    }
    off = end;
  }
  return out;
}

Future<_Layout> _analyze(RandomAccessFile raf) async {
  final l = _Layout();
  l.fileLen = await raf.length();
  final ebml = await _headerAt(raf, 0, l.fileLen);
  if (ebml == null || ebml.id != _idEbml || ebml.size < 0) {
    throw CoverException('Not a Matroska file.');
  }
  final ebmlPayload = await readAt(raf, ebml.headerLen, ebml.size);
  var docType = 'matroska';
  for (var o = 0; o < ebmlPayload.length;) {
    final c = parseEbmlHeader(ebmlPayload, o);
    if (c == null || c.size < 0) break;
    final cs = o + c.headerLen;
    if (c.id == _idDocType) {
      docType = latin1.decode(ebmlPayload.sublist(cs, min(cs + c.size, ebmlPayload.length)));
    }
    o = cs + c.size;
  }
  if (docType.replaceAll('\x00', '') != 'matroska') {
    throw CoverException('WebM files cannot hold attachments, so a cover cannot be embedded.');
  }
  final seg = await _headerAt(raf, ebml.end, l.fileLen);
  if (seg == null || seg.id != _idSegment) throw CoverException('Matroska segment not found.');
  final segHdr = parseEbmlHeader(await readAt(raf, seg.offset, 12), 0)!;
  l.segSizeOffset = seg.offset + segHdr.idLen;
  l.segSizeLen = segHdr.sizeLen;
  l.segSize = seg.size;
  l.segDataStart = seg.offset + seg.headerLen;
  final segEnd = l.segSize < 0 ? l.fileLen : min(l.fileLen, l.segDataStart + l.segSize);

  // Walk the level-1 elements in front of the first cluster.
  final found = <_Element>[];
  var off = l.segDataStart;
  int? firstCluster;
  _Element? prev;
  for (var guard = 0; off < segEnd && guard < 10000; guard++) {
    final e = await _headerAt(raf, off, l.fileLen);
    if (e == null) break;
    if (e.id == _idCluster) {
      firstCluster = off;
      break;
    }
    if (e.size < 0 || !_knownLevel1.contains(e.id) || e.end > segEnd) {
      throw CoverException('Unexpected structure in the Matroska header.');
    }
    if (e.id == _idSeekHead && l.seekHead == null) {
      l.seekHead = e;
    } else if (e.id == _idVoid && prev != null && identical(prev, l.seekHead)) {
      l.voidAfterSeekHead = e;
    }
    found.add(e);
    prev = e;
    off = e.end;
  }

  if (l.seekHead != null) {
    final sh = l.seekHead!;
    l.seeks = _parseSeekHead(await readAt(raf, sh.offset + sh.headerLen, sh.size));
  }

  // Elements behind the clusters are located through the seek head(s).
  final secondaryRefs = <int>{};
  if (firstCluster != null) {
    final tailStarts = <int>{};
    for (final s in l.seeks) {
      final abs = l.segDataStart + s.position;
      if (s.id != _idCluster && abs > firstCluster && abs < segEnd) tailStarts.add(abs);
    }
    final visited = <int>{};
    final queue = tailStarts.toList()..sort();
    while (queue.isNotEmpty) {
      var o = queue.removeAt(0);
      for (var guard = 0; o < segEnd && guard < 1000; guard++) {
        if (!visited.add(o)) break;
        final e = await _headerAt(raf, o, l.fileLen);
        if (e == null || e.size < 0 || !_knownLevel1.contains(e.id) || e.id == _idCluster) break;
        if (e.end > segEnd) break;
        found.add(e);
        if (e.id == _idSeekHead) {
          for (final s in _parseSeekHead(await readAt(raf, e.offset + e.headerLen, e.size))) {
            final abs = l.segDataStart + s.position;
            if (s.id == _idAttachments) secondaryRefs.add(abs);
            if (s.id != _idCluster && abs > firstCluster && abs < segEnd && !visited.contains(abs)) {
              queue.add(abs);
            }
          }
        }
        o = e.end;
      }
    }
  }

  final atts = found.where((e) => e.id == _idAttachments).toList();
  if (atts.length > 1) {
    throw CoverException('This file has more than one attachments section; not touching it.');
  }
  if (atts.isNotEmpty) {
    l.attachments = atts.first;
    l.attachmentsInSecondarySeekHead = secondaryRefs.contains(atts.first.offset);
    final a = atts.first;
    if (a.size > 1 << 30) throw CoverException('Attachments section is unexpectedly large.');
    l.files = _parseAttachments(await readAt(raf, a.offset + a.headerLen, a.size));
  }
  return l;
}

_Attached? _pickCover(List<_Attached> files) {
  _Attached? best;
  for (final f in files) {
    if (!_coverName.hasMatch(f.name)) continue;
    final lower = f.name.toLowerCase();
    if (lower.startsWith('cover.')) return f;
    best ??= f;
  }
  return best;
}

Future<ExistingCover?> readMatroskaCover(String path) async {
  final raf = await File(path).open();
  try {
    final l = await _analyze(raf);
    final c = _pickCover(l.files);
    if (c == null) return null;
    return ExistingCover(Uint8List.fromList(c.data), c.mime, c.name);
  } finally {
    await raf.close();
  }
}

Uint8List _encodeSeekHead(List<_SeekEntry> seeks, {int extraSizeLen = 0}) {
  final body = BytesBuilder(copy: false);
  for (final s in seeks) {
    final seek = BytesBuilder(copy: false)
      ..add(ebmlElement(_idSeekId, encodeEbmlId(s.id)))
      ..add(ebmlElement(_idSeekPosition, ebmlUint(s.position)));
    body.add(ebmlElement(_idSeek, seek.toBytes()));
  }
  final payload = body.toBytes();
  return ebmlElement(_idSeekHead, payload, sizeLen: minEbmlSizeLen(payload.length) + extraSizeLen);
}

Future<InPlaceEdit> planMatroskaCover(String path, Uint8List jpeg) async {
  final raf = await File(path).open();
  late _Layout l;
  try {
    l = await _analyze(raf);
  } finally {
    await raf.close();
  }
  if (l.seekHead == null) {
    throw CoverException(
        'This Matroska file has no seek head, so a cover cannot be added in place. '
        'Remux it once with MKVToolNix and try again.');
  }
  if (l.attachmentsInSecondarySeekHead) {
    throw CoverException(
        'This Matroska file uses a layout (secondary seek head) that is not supported for in-place edits. '
        'Remux it once with MKVToolNix and try again.');
  }
  if (l.segSize >= 0 && l.segDataStart + l.segSize != l.fileLen) {
    throw CoverException(
        'The file size does not match the size recorded in the file (truncated or has trailing data); not touching it.');
  }

  // New attachments element: the new cover first, every non-cover attachment kept as is.
  final rnd = Random.secure();
  var uid = 0;
  while (uid == 0) {
    uid = (rnd.nextInt(1 << 31) << 31) | rnd.nextInt(1 << 31);
  }
  final cover = BytesBuilder(copy: false)
    ..add(ebmlElement(_idFileName, utf8.encode('cover.jpg')))
    ..add(ebmlElement(_idFileMimeType, latin1.encode('image/jpeg')))
    ..add(ebmlElement(_idFileData, jpeg))
    ..add(ebmlElement(_idFileUid, ebmlUint(uid)));
  final body = BytesBuilder(copy: false)..add(ebmlElement(_idAttachedFile, cover.toBytes()));
  for (final f in l.files) {
    if (!_coverName.hasMatch(f.name)) body.add(f.raw);
  }
  final newAttachments = ebmlElement(_idAttachments, body.toBytes());

  final patches = <Patch>[];

  if (l.segSize >= 0) {
    final newSize = l.segSize + newAttachments.length;
    if (newSize > maxEbmlSize(l.segSizeLen)) {
      throw CoverException('No room to grow the segment size field; remux the file once with MKVToolNix.');
    }
    patches.add(Patch(l.segSizeOffset, encodeEbmlSize(newSize, l.segSizeLen)));
  }

  final seeks = [for (final s in l.seeks) _SeekEntry(s.id, s.position)];
  final newPos = l.fileLen - l.segDataStart;
  final existing = seeks.where((s) => s.id == _idAttachments).toList();
  if (existing.isEmpty) {
    seeks.add(_SeekEntry(_idAttachments, newPos));
  } else {
    seeks.removeWhere((s) => s.id == _idAttachments);
    seeks.add(_SeekEntry(_idAttachments, newPos));
  }
  final sh = l.seekHead!;
  final regionLen = (l.voidAfterSeekHead?.end ?? sh.end) - sh.offset;
  var encoded = _encodeSeekHead(seeks);
  var rest = regionLen - encoded.length;
  if (rest == 1) {
    encoded = _encodeSeekHead(seeks, extraSizeLen: 1);
    rest = 0;
  }
  if (rest < 0) {
    throw CoverException(
        'No free space next to the seek head to register the cover; remux the file once with MKVToolNix.');
  }
  final region = BytesBuilder(copy: false)..add(encoded);
  if (rest > 0) region.add(ebmlVoid(rest));
  patches.add(Patch(sh.offset, region.toBytes()));

  final old = l.attachments;
  if (old != null) {
    patches.add(Patch(old.offset, ebmlVoidHeader(old.total)));
  }

  return InPlaceEdit(originalLength: l.fileLen, append: newAttachments, patches: patches);
}
