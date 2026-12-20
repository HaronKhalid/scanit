import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ur.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ur'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'ScanIt'**
  String get appTitle;

  /// No description provided for @offlineBadge.
  ///
  /// In en, this message translates to:
  /// **'100% Offline · No Account · No Trackers'**
  String get offlineBadge;

  /// No description provided for @navHome.
  ///
  /// In en, this message translates to:
  /// **'Home'**
  String get navHome;

  /// No description provided for @navFiles.
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get navFiles;

  /// No description provided for @navTools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get navTools;

  /// No description provided for @navMe.
  ///
  /// In en, this message translates to:
  /// **'Me'**
  String get navMe;

  /// No description provided for @navLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navLibrary;

  /// No description provided for @navScanner.
  ///
  /// In en, this message translates to:
  /// **'Scan'**
  String get navScanner;

  /// No description provided for @navSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navSettings;

  /// No description provided for @emptyLibraryTitle.
  ///
  /// In en, this message translates to:
  /// **'No documents yet'**
  String get emptyLibraryTitle;

  /// No description provided for @emptyLibrarySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Scan a page or import an image or PDF completely offline.'**
  String get emptyLibrarySubtitle;

  /// No description provided for @actionScanDocument.
  ///
  /// In en, this message translates to:
  /// **'Scan Document'**
  String get actionScanDocument;

  /// No description provided for @actionImportFile.
  ///
  /// In en, this message translates to:
  /// **'Import Image or PDF'**
  String get actionImportFile;

  /// No description provided for @actionImportGallery.
  ///
  /// In en, this message translates to:
  /// **'Import from Gallery'**
  String get actionImportGallery;

  /// No description provided for @actionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get actionSave;

  /// No description provided for @actionCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get actionCancel;

  /// No description provided for @actionDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get actionDelete;

  /// No description provided for @actionRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get actionRename;

  /// No description provided for @actionMove.
  ///
  /// In en, this message translates to:
  /// **'Move to Folder'**
  String get actionMove;

  /// No description provided for @actionShare.
  ///
  /// In en, this message translates to:
  /// **'Share'**
  String get actionShare;

  /// No description provided for @actionExportPdf.
  ///
  /// In en, this message translates to:
  /// **'Export PDF'**
  String get actionExportPdf;

  /// No description provided for @actionExportDocx.
  ///
  /// In en, this message translates to:
  /// **'Export Word (.docx)'**
  String get actionExportDocx;

  /// No description provided for @actionRunOcr.
  ///
  /// In en, this message translates to:
  /// **'Run OCR'**
  String get actionRunOcr;

  /// No description provided for @actionEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get actionEdit;

  /// No description provided for @actionCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get actionCopy;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search documents & OCR text...'**
  String get searchHint;

  /// No description provided for @folderAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get folderAll;

  /// No description provided for @newFolder.
  ///
  /// In en, this message translates to:
  /// **'New Folder'**
  String get newFolder;

  /// No description provided for @sortUpdated.
  ///
  /// In en, this message translates to:
  /// **'Recently Updated'**
  String get sortUpdated;

  /// No description provided for @sortName.
  ///
  /// In en, this message translates to:
  /// **'Name (A–Z)'**
  String get sortName;

  /// No description provided for @sortSize.
  ///
  /// In en, this message translates to:
  /// **'File Size'**
  String get sortSize;

  /// No description provided for @sortPages.
  ///
  /// In en, this message translates to:
  /// **'Page Count'**
  String get sortPages;

  /// No description provided for @documentCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{0 documents} =1{1 document} other{{count} documents}}'**
  String documentCount(int count);

  /// No description provided for @pageIndicator.
  ///
  /// In en, this message translates to:
  /// **'Page {current} of {total}'**
  String pageIndicator(int current, int total);

  /// No description provided for @scannerAutoEdge.
  ///
  /// In en, this message translates to:
  /// **'Auto-Edge'**
  String get scannerAutoEdge;

  /// No description provided for @scannerManual.
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get scannerManual;

  /// No description provided for @scannerPausedTitle.
  ///
  /// In en, this message translates to:
  /// **'Camera paused to save battery'**
  String get scannerPausedTitle;

  /// No description provided for @scannerTapToResume.
  ///
  /// In en, this message translates to:
  /// **'Tap to Resume'**
  String get scannerTapToResume;

  /// No description provided for @filterOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get filterOriginal;

  /// No description provided for @filterBw.
  ///
  /// In en, this message translates to:
  /// **'B&W'**
  String get filterBw;

  /// No description provided for @filterGrayscale.
  ///
  /// In en, this message translates to:
  /// **'Grayscale'**
  String get filterGrayscale;

  /// No description provided for @filterColor.
  ///
  /// In en, this message translates to:
  /// **'Color'**
  String get filterColor;

  /// No description provided for @filterMagic.
  ///
  /// In en, this message translates to:
  /// **'Magic'**
  String get filterMagic;

  /// No description provided for @ocrLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get ocrLanguageEnglish;

  /// No description provided for @ocrLanguageUrdu.
  ///
  /// In en, this message translates to:
  /// **'Urdu'**
  String get ocrLanguageUrdu;

  /// No description provided for @ocrLanguageBoth.
  ///
  /// In en, this message translates to:
  /// **'English + Urdu'**
  String get ocrLanguageBoth;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsTheme.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsTheme;

  /// No description provided for @settingsThemeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsThemeSystem;

  /// No description provided for @settingsThemeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get settingsThemeLight;

  /// No description provided for @settingsThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get settingsThemeDark;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'App Language'**
  String get settingsLanguage;

  /// No description provided for @settingsLanguageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get settingsLanguageEnglish;

  /// No description provided for @settingsLanguageUrdu.
  ///
  /// In en, this message translates to:
  /// **'اردو (Urdu)'**
  String get settingsLanguageUrdu;

  /// No description provided for @settingsDefaultQuality.
  ///
  /// In en, this message translates to:
  /// **'Default Scan Quality'**
  String get settingsDefaultQuality;

  /// No description provided for @settingsDefaultOcrLanguage.
  ///
  /// In en, this message translates to:
  /// **'Default OCR Language'**
  String get settingsDefaultOcrLanguage;

  /// No description provided for @settingsAutoEdgeDetect.
  ///
  /// In en, this message translates to:
  /// **'Auto Edge Detection'**
  String get settingsAutoEdgeDetect;

  /// No description provided for @settingsAutoSaveGallery.
  ///
  /// In en, this message translates to:
  /// **'Save Copies to Gallery'**
  String get settingsAutoSaveGallery;

  /// No description provided for @settingsStorageManagement.
  ///
  /// In en, this message translates to:
  /// **'Storage Management'**
  String get settingsStorageManagement;

  /// No description provided for @settingsClearCache.
  ///
  /// In en, this message translates to:
  /// **'Clear Temporary Cache'**
  String get settingsClearCache;

  /// No description provided for @qualityLow.
  ///
  /// In en, this message translates to:
  /// **'Low (1200px)'**
  String get qualityLow;

  /// No description provided for @qualityMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium (1800px)'**
  String get qualityMedium;

  /// No description provided for @qualityHigh.
  ///
  /// In en, this message translates to:
  /// **'High (2480px)'**
  String get qualityHigh;

  /// No description provided for @qualityOriginal.
  ///
  /// In en, this message translates to:
  /// **'Original'**
  String get qualityOriginal;

  /// No description provided for @screenCropTitle.
  ///
  /// In en, this message translates to:
  /// **'Crop & Perspective'**
  String get screenCropTitle;

  /// No description provided for @screenEnhanceTitle.
  ///
  /// In en, this message translates to:
  /// **'Enhance & Filters'**
  String get screenEnhanceTitle;

  /// No description provided for @screenOcrTitle.
  ///
  /// In en, this message translates to:
  /// **'OCR Editor'**
  String get screenOcrTitle;

  /// No description provided for @screenEditorTitle.
  ///
  /// In en, this message translates to:
  /// **'Document Editor'**
  String get screenEditorTitle;

  /// No description provided for @screenReaderTitle.
  ///
  /// In en, this message translates to:
  /// **'Document Reader'**
  String get screenReaderTitle;

  /// No description provided for @placeholderScreenNotice.
  ///
  /// In en, this message translates to:
  /// **'Module scaffold ready for Phase 3 integration.'**
  String get placeholderScreenNotice;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ur'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ur':
      return AppLocalizationsUr();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
