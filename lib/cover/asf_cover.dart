// Cover art in ASF files (WMV, ASF): the "WM/Picture" attribute, which
// Windows shows as the file's thumbnail.
//
// ASF keeps all metadata in the Header Object at the very start of the file,
// so a cover cannot be appended at the end as in MKV and MP4. Instead a new
// file is written next to the original (new header, then every byte after
// the old header copied unchanged), checked, and only then moved over the
// original. The audio/video data is never re-encoded or re-packaged; nothing
// in ASF refers to absolute file positions, so it may move.
import 'dart:io';
import 'dart:typed_data';

import 'cover_types.dart';

Uint8List _guid(String text) {
  final hex = text.replaceAll('-', '');
  final b = [for (var i = 0; i < 32; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)];
  // The first three fields are stored little-endian.
  return Uint8List.fromList([b[3], b[2], b[1], b[0], b[5], b[4], b[7], b[6], ...b.sublist(8)]);
}

final asfHeaderGuid = _guid('75B22630-668E-11CF-A6D9-00AA0062CE6C');
final _dataGuid = _guid('75B22636-668E-11CF-A6D9-00AA0062CE6C');
final _filePropertiesGuid = _guid('8CABDCA1-A947-11CF-8EE4-00C00C205365');
final _headerExtensionGuid = _guid('5FBF03B5-A92E-11CF-8EE3-00C00C205365');
final _extendedContentGuid = _guid('D2D0A440-E307-11D2-97F0-00A0C95EA850');
final _metadataGuid = _guid('C5F8CBEA-5BAF-4877-8467-AA8C44FA4CCA');
final _metadataLibraryGuid = _guid('44231C94-9498-49D1-A141-1D134E457054');
final _digitalSignatureGuid = _guid('2211B3FC-BD23-11D2-B4B7-00A0C955FC6E');

const _maxHeader = 64 * 1024 * 1024;
const _pictureName = 'WM/Picture';
const _partSuffix = '.coverix-part';

bool _is(Uint8List data, int offset, Uint8List guid) {
  if (offset + 16 > data.length) return false;
  for (var i = 0; i < 16; i++) {
    if (data[offset + i] != guid[i]) return false;
  }
  return true;
}

int _u16(Uint8List d, int o) => d[o] | d[o + 1] << 8;
int _u32(Uint8List d, int o) => _u16(d, o) | _u16(d, o + 2) << 16;
int _u64(Uint8List d, int o) => _u32(d, o) + _u32(d, o + 4) * 0x100000000;

Uint8List _le(int value, int bytes) {
  final out = Uint8List(bytes);
  var v = value;
  for (var i = 0; i < bytes; i++) {
    out[i] = v % 256;
    v ~/= 256;
  }
  return out;
}

Uint8List _utf16z(String s) => Uint8List.fromList([for (final c in s.codeUnits) ...[c & 0xFF, c >> 8], 0, 0]);

String _readUtf16(Uint8List d, int start, int end) {
  final units = <int>[];
  for (var i = start; i + 1 < end; i += 2) {
    final c = _u16(d, i);
    if (c == 0) break;
    units.add(c);
  }
  return String.fromCharCodes(units);
}

Never _bad(String what) => throw CoverException('This WMV file has a structure the writer does not handle ($what).');

/// One object inside a list of ASF objects: [start] and [size] in the buffer.
class _Obj {
  _Obj(this.start, this.size);
  final int start;
  final int size;
}

List<_Obj> _objects(Uint8List d, int start, int end) {
  final out = <_Obj>[];
  var o = start;
  while (o < end) {
    if (o + 24 > end) _bad('truncated object');
    final size = _u64(d, o + 16);
    if (size < 24 || o + size > end) _bad('object size');
    out.add(_Obj(o, size));
    o += size;
  }
  return out;
}

/// Reads the whole Header Object of [path]; throws when it is not a plain
/// ASF file (header first, data object right after it).
Future<Uint8List> _readHeader(String path) async {
  final raf = await File(path).open();
  try {
    final length = await raf.length();
    final head = await raf.read(30);
    if (head.length < 30 || !_is(head, 0, asfHeaderGuid)) _bad('no ASF header');
    final size = _u64(head, 16);
    if (size < 30 || size > _maxHeader || size + 24 > length) _bad('header size');
    await raf.setPosition(0);
    final header = await raf.read(size);
    final next = await raf.read(24);
    if (header.length != size || !_is(next, 0, _dataGuid)) _bad('no data object after the header');
    return header;
  } finally {
    await raf.close();
  }
}

/// A WM/Picture value: picture type, MIME type and the image bytes.
class _Picture {
  _Picture(this.type, this.mime, this.bytes);
  final int type;
  final String mime;
  final Uint8List bytes;
}

_Picture? _parsePicture(Uint8List d, int start, int end) {
  if (start + 5 > end) return null;
  final type = d[start];
  final length = _u32(d, start + 1);
  var o = start + 5;
  int skipString() {
    final from = o;
    while (o + 1 < end && _u16(d, o) != 0) {
      o += 2;
    }
    o += 2;
    return from;
  }

  final mimeAt = skipString();
  final mime = _readUtf16(d, mimeAt, end);
  skipString(); // description
  if (o + length > end) return null;
  return _Picture(type, mime, Uint8List.sublistView(d, o, o + length));
}

/// The records of a Metadata or Metadata Library object: name and value span.
class _Record {
  _Record(this.start, this.end, this.name, this.valueStart, this.valueEnd);
  final int start, end;
  final String name;
  final int valueStart, valueEnd;
}

List<_Record> _metadataRecords(Uint8List d, _Obj obj) {
  final end = obj.start + obj.size;
  if (obj.size < 26) _bad('metadata object');
  final count = _u16(d, obj.start + 24);
  var o = obj.start + 26;
  final out = <_Record>[];
  for (var i = 0; i < count; i++) {
    if (o + 12 > end) _bad('metadata record');
    final nameLen = _u16(d, o + 4);
    final dataLen = _u32(d, o + 8);
    final nameAt = o + 12;
    final valueAt = nameAt + nameLen;
    if (valueAt + dataLen > end) _bad('metadata record size');
    out.add(_Record(o, valueAt + dataLen, _readUtf16(d, nameAt, valueAt), valueAt, valueAt + dataLen));
    o = valueAt + dataLen;
  }
  return out;
}

List<_Record> _extendedContentRecords(Uint8List d, _Obj obj) {
  final end = obj.start + obj.size;
  if (obj.size < 26) _bad('content description');
  final count = _u16(d, obj.start + 24);
  var o = obj.start + 26;
  final out = <_Record>[];
  for (var i = 0; i < count; i++) {
    if (o + 2 > end) _bad('content descriptor');
    final nameLen = _u16(d, o);
    final nameAt = o + 2;
    if (nameAt + nameLen + 4 > end) _bad('content descriptor');
    final valueLen = _u16(d, nameAt + nameLen + 2);
    final valueAt = nameAt + nameLen + 4;
    if (valueAt + valueLen > end) _bad('content descriptor size');
    out.add(_Record(o, valueAt + valueLen, _readUtf16(d, nameAt, nameAt + nameLen), valueAt, valueAt + valueLen));
    o = valueAt + valueLen;
  }
  return out;
}

List<_Obj> _extensionObjects(Uint8List d, _Obj ext) {
  if (ext.size < 46) _bad('header extension');
  final dataSize = _u32(d, ext.start + 42);
  if (dataSize != ext.size - 46) _bad('header extension size');
  return _objects(d, ext.start + 46, ext.start + ext.size);
}

List<_Picture> _pictures(Uint8List header) {
  final out = <_Picture>[];
  void take(List<_Record> records) {
    for (final r in records) {
      if (r.name != _pictureName) continue;
      final p = _parsePicture(header, r.valueStart, r.valueEnd);
      if (p != null && p.bytes.isNotEmpty) out.add(p);
    }
  }

  for (final obj in _objects(header, 30, header.length)) {
    if (_is(header, obj.start, _extendedContentGuid)) {
      take(_extendedContentRecords(header, obj));
    } else if (_is(header, obj.start, _headerExtensionGuid)) {
      for (final sub in _extensionObjects(header, obj)) {
        if (_is(header, sub.start, _metadataGuid) || _is(header, sub.start, _metadataLibraryGuid)) {
          take(_metadataRecords(header, sub));
        }
      }
    }
  }
  return out;
}

/// The embedded cover of an ASF file: the front-cover picture when there is
/// one, else the first picture.
Future<ExistingCover?> readAsfCover(String path) async {
  final pictures = _pictures(await _readHeader(path));
  if (pictures.isEmpty) return null;
  final p = pictures.firstWhere((p) => p.type == 3, orElse: () => pictures.first);
  return ExistingCover(Uint8List.fromList(p.bytes), p.mime.isEmpty ? 'image/jpeg' : p.mime, _pictureName);
}

Uint8List _join(List<List<int>> parts) {
  final b = BytesBuilder(copy: false);
  for (final p in parts) {
    b.add(p);
  }
  return b.toBytes();
}

/// [obj] without its WM/Picture records (same bytes when it has none).
Uint8List _withoutPictures(Uint8List d, _Obj obj, List<_Record> records) {
  final keep = records.where((r) => r.name != _pictureName).toList();
  if (keep.length == records.length) return Uint8List.sublistView(d, obj.start, obj.start + obj.size);
  final body = _join([for (final r in keep) Uint8List.sublistView(d, r.start, r.end)]);
  return _join([
    Uint8List.sublistView(d, obj.start, obj.start + 16),
    _le(26 + body.length, 8),
    _le(keep.length, 2),
    body,
  ]);
}

/// The Header Object [header] with [jpeg] as its only WM/Picture.
/// [fileLength] is the length of the file the header was read from.
Uint8List buildAsfHeader(Uint8List header, Uint8List jpeg, int fileLength) {
  final picture = _join([
    [3], // picture type: front cover
    _le(jpeg.length, 4),
    _utf16z('image/jpeg'),
    _utf16z(''),
    jpeg,
  ]);
  final name = _utf16z(_pictureName);
  final record = _join([
    _le(0, 2), // language list index
    _le(0, 2), // stream number: the whole file
    _le(name.length, 2),
    _le(1, 2), // data type: byte array
    _le(picture.length, 4),
    name,
    picture,
  ]);

  final children = _objects(header, 30, header.length);
  if (_u32(header, 24) != children.length) _bad('object count');
  var sawExtension = false;
  final rebuilt = <Uint8List>[];
  int? filePropertiesAt; // index into rebuilt
  for (final obj in children) {
    if (_is(header, obj.start, _digitalSignatureGuid)) {
      throw CoverException('This WMV file is digitally signed; changing it would break the signature.');
    }
    if (_is(header, obj.start, _extendedContentGuid)) {
      rebuilt.add(_withoutPictures(header, obj, _extendedContentRecords(header, obj)));
    } else if (_is(header, obj.start, _headerExtensionGuid)) {
      if (sawExtension) _bad('two header extensions');
      sawExtension = true;
      final subs = <Uint8List>[];
      var added = false;
      for (final sub in _extensionObjects(header, obj)) {
        final library = _is(header, sub.start, _metadataLibraryGuid);
        if (library || _is(header, sub.start, _metadataGuid)) {
          final records = _metadataRecords(header, sub);
          var bytes = _withoutPictures(header, sub, records);
          if (library && !added) {
            final count = _u16(bytes, 24) + 1;
            bytes = _join([
              Uint8List.sublistView(bytes, 0, 16),
              _le(bytes.length + record.length, 8),
              _le(count, 2),
              Uint8List.sublistView(bytes, 26),
              record,
            ]);
            added = true;
          }
          subs.add(bytes);
        } else {
          subs.add(Uint8List.sublistView(header, sub.start, sub.start + sub.size));
        }
      }
      if (!added) {
        subs.add(_join([_metadataLibraryGuid, _le(26 + record.length, 8), _le(1, 2), record]));
      }
      final data = _join(subs);
      if (data.length > 0xFFFFFFFF) _bad('header extension too large');
      rebuilt.add(_join([
        Uint8List.sublistView(header, obj.start, obj.start + 16),
        _le(46 + data.length, 8),
        Uint8List.sublistView(header, obj.start + 24, obj.start + 42),
        _le(data.length, 4),
        data,
      ]));
    } else {
      if (_is(header, obj.start, _filePropertiesGuid)) filePropertiesAt = rebuilt.length;
      rebuilt.add(Uint8List.sublistView(header, obj.start, obj.start + obj.size));
    }
  }
  if (!sawExtension) _bad('no header extension');

  final body = _join(rebuilt);
  final newSize = 30 + body.length;
  if (newSize > _maxHeader) throw CoverException('The cover is too large for this file.');
  // The File Properties object records the file size; keep it true.
  if (filePropertiesAt != null) {
    final fp = Uint8List.fromList(rebuilt[filePropertiesAt]);
    if (fp.length >= 48 && _u64(fp, 40) == fileLength) {
      fp.setRange(40, 48, _le(fileLength - header.length + newSize, 8));
      rebuilt[filePropertiesAt] = fp;
    }
  }
  return _join([
    Uint8List.sublistView(header, 0, 16),
    _le(newSize, 8),
    Uint8List.sublistView(header, 24, 30),
    ...rebuilt,
  ]);
}

/// Embeds [jpeg] as the cover (WM/Picture) of the ASF file at [path],
/// replacing any picture already there.
///
/// A complete new file is written next to the original and compared with it
/// before it takes the original's place, so an interruption at any point
/// leaves the original as it was. Needs free space for a second copy.
/// [stopBeforeReplace] is a test hook: stop as if interrupted at that point.
Future<void> writeAsfCover(String path, Uint8List jpeg,
    {void Function(double)? onProgress, bool stopBeforeReplace = false}) async {
  final source = File(path);
  final length = await source.length();
  final header = await _readHeader(path);
  final newHeader = buildAsfHeader(header, jpeg, length);
  final part = File('$path$_partSuffix');
  if (await part.exists()) await part.delete(); // left by an interrupted earlier run
  const chunk = 4 * 1024 * 1024;
  final rest = length - header.length;
  try {
    final out = await part.open(mode: FileMode.write);
    final inp = await source.open();
    try {
      await out.writeFrom(newHeader);
      await inp.setPosition(header.length);
      var done = 0;
      while (done < rest) {
        final data = await inp.read(rest - done < chunk ? rest - done : chunk);
        if (data.isEmpty) throw CoverException('The file ended while it was being copied.');
        await out.writeFrom(data);
        done += data.length;
        onProgress?.call(done / rest / 2);
      }
      await out.flush();
    } finally {
      await inp.close();
      await out.close();
    }

    // Check the new file: its length, its cover, and every byte after the header.
    if (await part.length() != newHeader.length + rest) {
      throw CoverException('Verification failed after writing; the original was kept.');
    }
    final back = await readAsfCover(part.path);
    if (back == null || !_sameBytes(back.bytes, jpeg)) {
      throw CoverException('Verification failed after writing; the original was kept.');
    }
    final a = await source.open();
    final b = await part.open();
    try {
      await a.setPosition(header.length);
      await b.setPosition(newHeader.length);
      var done = 0;
      while (done < rest) {
        final want = rest - done < chunk ? rest - done : chunk;
        final x = await a.read(want);
        final y = await b.read(want);
        if (x.isEmpty || !_sameBytes(x, y)) {
          throw CoverException('The copy is not identical to the original; the original was kept.');
        }
        done += x.length;
        onProgress?.call(.5 + done / rest / 2);
      }
    } finally {
      await a.close();
      await b.close();
    }
    if (stopBeforeReplace) return;
    await part.rename(path);
  } catch (e) {
    try {
      if (await part.exists()) await part.delete();
    } catch (_) {}
    if (e is FileSystemException) {
      throw CoverException('Could not write the new file (${e.osError?.message ?? e.message}).');
    }
    rethrow;
  }
}

bool _sameBytes(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Whether [head] (the first bytes of a file) starts an ASF file.
bool isAsf(List<int> head) => head.length >= 16 && _is(Uint8List.fromList(head.sublist(0, 16)), 0, asfHeaderGuid);
