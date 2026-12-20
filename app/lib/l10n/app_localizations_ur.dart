// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Urdu (`ur`).
class AppLocalizationsUr extends AppLocalizations {
  AppLocalizationsUr([String locale = 'ur']) : super(locale);

  @override
  String get appTitle => 'اسکین اِٹ';

  @override
  String get offlineBadge =>
      '100% آف لائن · کوئی اکاؤنٹ نہیں · کوئی ٹریکر نہیں';

  @override
  String get navHome => 'ہوم';

  @override
  String get navFiles => 'فائلیں';

  @override
  String get navTools => 'ٹولز';

  @override
  String get navMe => 'میں';

  @override
  String get navLibrary => 'لائبریری';

  @override
  String get navScanner => 'اسکین';

  @override
  String get navSettings => 'ترتیبات';

  @override
  String get emptyLibraryTitle => 'ابھی کوئی دستاویز نہیں';

  @override
  String get emptyLibrarySubtitle =>
      'صفحہ اسکین کریں یا تصویر یا پی ڈی ایف مکمل طور پر آف لائن درآمد کریں۔';

  @override
  String get actionScanDocument => 'دستاویز اسکین کریں';

  @override
  String get actionImportFile => 'تصویر یا پی ڈی ایف درآمد کریں';

  @override
  String get actionImportGallery => 'گیلری سے درآمد کریں';

  @override
  String get actionSave => 'محفوظ کریں';

  @override
  String get actionCancel => 'منسوخ کریں';

  @override
  String get actionDelete => 'حذف کریں';

  @override
  String get actionRename => 'نام تبدیل کریں';

  @override
  String get actionMove => 'فولڈر میں منتقل کریں';

  @override
  String get actionShare => 'شیئر کریں';

  @override
  String get actionExportPdf => 'پی ڈی ایف برآمد کریں';

  @override
  String get actionExportDocx => 'ورڈ (.docx) برآمد کریں';

  @override
  String get actionRunOcr => 'او سی آر چلائیں';

  @override
  String get actionEdit => 'ترمیم کریں';

  @override
  String get actionCopy => 'کاپی کریں';

  @override
  String get searchHint => 'دستاویزات اور او سی آر متن تلاش کریں...';

  @override
  String get folderAll => 'تمام';

  @override
  String get newFolder => 'نیا فولڈر';

  @override
  String get sortUpdated => 'حالیہ اپ ڈیٹ';

  @override
  String get sortName => 'نام (A–Z)';

  @override
  String get sortSize => 'فائل کا سائز';

  @override
  String get sortPages => 'صفحات کی تعداد';

  @override
  String documentCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count دستاویزات',
      one: '1 دستاویز',
      zero: '0 دستاویزات',
    );
    return '$_temp0';
  }

  @override
  String pageIndicator(int current, int total) {
    return 'صفحہ $current از $total';
  }

  @override
  String get scannerAutoEdge => 'خودکار کنارے';

  @override
  String get scannerManual => 'دستی';

  @override
  String get scannerPausedTitle => 'بیٹری بچانے کے لیے کیمرہ روک دیا گیا';

  @override
  String get scannerTapToResume => 'دوبارہ شروع کرنے کے لیے تھپتھپائیں';

  @override
  String get filterOriginal => 'اصل';

  @override
  String get filterBw => 'سیاہ و سفید';

  @override
  String get filterGrayscale => 'گرے اسکیل';

  @override
  String get filterColor => 'رنگین';

  @override
  String get filterMagic => 'میجک';

  @override
  String get ocrLanguageEnglish => 'انگریزی';

  @override
  String get ocrLanguageUrdu => 'اردو';

  @override
  String get ocrLanguageBoth => 'انگریزی + اردو';

  @override
  String get settingsTitle => 'ترتیبات';

  @override
  String get settingsTheme => 'ظاہری شکل';

  @override
  String get settingsThemeSystem => 'سسٹم';

  @override
  String get settingsThemeLight => 'روشن';

  @override
  String get settingsThemeDark => 'تاریک';

  @override
  String get settingsLanguage => 'ایپ کی زبان';

  @override
  String get settingsLanguageEnglish => 'English';

  @override
  String get settingsLanguageUrdu => 'اردو (RTL)';

  @override
  String get settingsDefaultQuality => 'معیاری اسکین کوالٹی';

  @override
  String get settingsDefaultOcrLanguage => 'معیاری او سی آر زبان';

  @override
  String get settingsAutoEdgeDetect => 'خودکار کناروں کی شناخت';

  @override
  String get settingsAutoSaveGallery => 'گیلری میں کاپیاں محفوظ کریں';

  @override
  String get settingsStorageManagement => 'اسٹوریج کا انتظام';

  @override
  String get settingsClearCache => 'عارضی کیش صاف کریں';

  @override
  String get qualityLow => 'کم (1200px)';

  @override
  String get qualityMedium => 'درمیانی (1800px)';

  @override
  String get qualityHigh => 'اعلیٰ (2480px)';

  @override
  String get qualityOriginal => 'اصل';

  @override
  String get screenCropTitle => 'کراپ اور تناظر';

  @override
  String get screenEnhanceTitle => 'بہتری اور فلٹرز';

  @override
  String get screenOcrTitle => 'او سی آر ایڈیٹر';

  @override
  String get screenEditorTitle => 'دستاویز ایڈیٹر';

  @override
  String get screenReaderTitle => 'دستاویز ریڈر';

  @override
  String get placeholderScreenNotice =>
      'ماڈیول اسکیفولڈ فیز 3 انضمام کے لیے تیار ہے۔';
}
