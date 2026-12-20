// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'ScanIt';

  @override
  String get offlineBadge => '100% Offline · No Account · No Trackers';

  @override
  String get navHome => 'Home';

  @override
  String get navFiles => 'Files';

  @override
  String get navTools => 'Tools';

  @override
  String get navMe => 'Me';

  @override
  String get navLibrary => 'Library';

  @override
  String get navScanner => 'Scan';

  @override
  String get navSettings => 'Settings';

  @override
  String get emptyLibraryTitle => 'No documents yet';

  @override
  String get emptyLibrarySubtitle =>
      'Scan a page or import an image or PDF completely offline.';

  @override
  String get actionScanDocument => 'Scan Document';

  @override
  String get actionImportFile => 'Import Image or PDF';

  @override
  String get actionImportGallery => 'Import from Gallery';

  @override
  String get actionSave => 'Save';

  @override
  String get actionCancel => 'Cancel';

  @override
  String get actionDelete => 'Delete';

  @override
  String get actionRename => 'Rename';

  @override
  String get actionMove => 'Move to Folder';

  @override
  String get actionShare => 'Share';

  @override
  String get actionExportPdf => 'Export PDF';

  @override
  String get actionExportDocx => 'Export Word (.docx)';

  @override
  String get actionRunOcr => 'Run OCR';

  @override
  String get actionEdit => 'Edit';

  @override
  String get actionCopy => 'Copy';

  @override
  String get searchHint => 'Search documents & OCR text...';

  @override
  String get folderAll => 'All';

  @override
  String get newFolder => 'New Folder';

  @override
  String get sortUpdated => 'Recently Updated';

  @override
  String get sortName => 'Name (A–Z)';

  @override
  String get sortSize => 'File Size';

  @override
  String get sortPages => 'Page Count';

  @override
  String documentCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count documents',
      one: '1 document',
      zero: '0 documents',
    );
    return '$_temp0';
  }

  @override
  String pageIndicator(int current, int total) {
    return 'Page $current of $total';
  }

  @override
  String get scannerAutoEdge => 'Auto-Edge';

  @override
  String get scannerManual => 'Manual';

  @override
  String get scannerPausedTitle => 'Camera paused to save battery';

  @override
  String get scannerTapToResume => 'Tap to Resume';

  @override
  String get filterOriginal => 'Original';

  @override
  String get filterBw => 'B&W';

  @override
  String get filterGrayscale => 'Grayscale';

  @override
  String get filterColor => 'Color';

  @override
  String get filterMagic => 'Magic';

  @override
  String get ocrLanguageEnglish => 'English';

  @override
  String get ocrLanguageUrdu => 'Urdu';

  @override
  String get ocrLanguageBoth => 'English + Urdu';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsTheme => 'Appearance';

  @override
  String get settingsThemeSystem => 'System';

  @override
  String get settingsThemeLight => 'Light';

  @override
  String get settingsThemeDark => 'Dark';

  @override
  String get settingsLanguage => 'App Language';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsLanguageUrdu => 'اردو (Urdu)';

  @override
  String get settingsDefaultQuality => 'Default Scan Quality';

  @override
  String get settingsDefaultOcrLanguage => 'Default OCR Language';

  @override
  String get settingsAutoEdgeDetect => 'Auto Edge Detection';

  @override
  String get settingsAutoSaveGallery => 'Save Copies to Gallery';

  @override
  String get settingsStorageManagement => 'Storage Management';

  @override
  String get settingsClearCache => 'Clear Temporary Cache';

  @override
  String get qualityLow => 'Low (1200px)';

  @override
  String get qualityMedium => 'Medium (1800px)';

  @override
  String get qualityHigh => 'High (2480px)';

  @override
  String get qualityOriginal => 'Original';

  @override
  String get screenCropTitle => 'Crop & Perspective';

  @override
  String get screenEnhanceTitle => 'Enhance & Filters';

  @override
  String get screenOcrTitle => 'OCR Editor';

  @override
  String get screenEditorTitle => 'Document Editor';

  @override
  String get screenReaderTitle => 'Document Reader';

  @override
  String get placeholderScreenNotice =>
      'Module scaffold ready for Phase 3 integration.';
}
