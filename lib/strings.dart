import 'dart:io';

/// UI strings. Turkish when the system language is Turkish, English otherwise.
class S {
  static final bool _tr = Platform.localeName.toLowerCase().startsWith('tr');

  static String _t(String en, String tr) => _tr ? tr : en;

  static String get dropHint => _t('Drop a video here', 'Bir videoyu buraya bırak');
  static String get dropSubHint => _t('or click to choose a file', 'ya da tıklayıp dosya seç');
  static String get setCover => _t('Set this frame as cover (C)', 'Bu kareyi kapak yap (C)');
  static String get currentCover => _t('Current cover', 'Şimdiki kapak');
  static String get replaceTitle => _t('Replace the existing cover?', 'Var olan kapak değiştirilsin mi?');
  static String get oldCover => _t('Existing cover', 'Var olan kapak');
  static String get newCover => _t('New cover', 'Yeni kapak');
  static String get replace => _t('Replace', 'Değiştir');
  static String get cancel => _t('Cancel', 'Vazgeç');
  static String get embedded => _t('Cover embedded in the file.', 'Kapak dosyaya gömüldü.');
  static String get captureFailed => _t('Could not capture the frame.', 'Kare alınamadı.');
  static String get writeFailed => _t('Cover was not written:', 'Kapak yazılamadı:');
  static String get recovered => _t(
      'An interrupted earlier edit of this file was undone.', 'Bu dosyada yarıda kalmış önceki yazma geri alındı.');
  static String cannotHoldCover(String? format) => _t(
      '${format ?? 'This file type'} cannot hold a cover image. Only MKV and MP4/M4V can.',
      '${format ?? 'Bu dosya türü'} içine kapak gömülemiyor. Yalnızca MKV ve MP4/M4V destekler.');
  static String get openFile => _t('Open another video (O)', 'Başka video aç (O)');
  static String get convertAndSetCover => _t('Convert to MKV and set cover (C)', 'MKV\'ye çevir ve kapak yap (C)');
  static String convertHint(String format) => _t(
      '$format cannot hold a cover; it can be converted to MKV first.',
      '$format içine kapak gömülemiyor; MKV\'ye çevrilerek yapılır.');
  static String get convertTitle => _t('Convert to MKV and delete the original?', 'MKV\'ye çevrilip asıl dosya silinsin mi?');
  static String convertBody(String oldName, String newName) => _t(
      '"$oldName" will be repackaged as "$newName" in the same folder (video and audio are copied, not re-encoded) '
          'and this frame will be embedded as its cover.\n\n'
          'After the new file has been checked against the original, "$oldName" is deleted. This cannot be undone.',
      '"$oldName", aynı klasörde "$newName" olarak yeniden paketlenecek (görüntü ve ses kopyalanır, yeniden kodlanmaz) '
          've bu kare kapak olarak gömülecek.\n\n'
          'Yeni dosya aslıyla karşılaştırılıp doğrulandıktan sonra "$oldName" silinir. Bu geri alınamaz.');
  static String get convert => _t('Convert and delete', 'Çevir ve sil');
  static String get converting => _t('Converting', 'Çevriliyor');
  static String converted(String name) => _t('Saved as $name with the cover; the original was deleted.',
      '$name olarak kaydedildi, kapak gömüldü; asıl dosya silindi.');
  static String get convertFailed => _t('Not converted:', 'Çevrilemedi:');
  static String get cropTitle => _t('Choose the part to use as cover', 'Kapak olacak bölümü seç');
  static String get cropHint => _t(
      'Drag the frame to move it, drag a corner or scroll to resize.',
      'Çerçeveyi sürükleyerek taşı; köşesinden çekerek ya da kaydırarak boyutlandır.');
  static String get useWholeFrame => _t('Use whole frame', 'Tüm kareyi kullan');
  static String get useCrop => _t('Use this part', 'Bu bölümü kullan');
  static String get prevFrame => _t('Previous frame (,)', 'Önceki kare (,)');
  static String get nextFrame => _t('Next frame (.)', 'Sonraki kare (.)');
  static String get playPause => _t('Play / pause (Space)', 'Oynat / duraklat (Boşluk)');
}
