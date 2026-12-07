import 'package:flutter/material.dart';

import 'enhancement_params.dart';

/// Theme selection preference.
enum AppThemeMode {
  system,
  light,
  dark;

  ThemeMode toFlutterThemeMode() => switch (this) {
    AppThemeMode.system => ThemeMode.system,
    AppThemeMode.light => ThemeMode.light,
    AppThemeMode.dark => ThemeMode.dark,
  };

  static AppThemeMode fromName(String? value) {
    return AppThemeMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppThemeMode.system,
    );
  }
}

/// User application preferences persisted via `SharedPreferences`.
@immutable
class AppSettings {
  const AppSettings({
    this.themeMode = AppThemeMode.system,
    this.localeCode = 'en',
    this.defaultQuality = ScanQuality.high,
    this.defaultOcrLanguage = OcrLanguage.eng,
    this.autoEdgeDetect = true,
    this.autoSaveToGallery = false,
  });

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    return AppSettings(
      themeMode: AppThemeMode.fromName(json['themeMode'] as String?),
      localeCode: (json['localeCode'] as String?) == 'ur' ? 'ur' : 'en',
      defaultQuality: ScanQuality.fromName(json['defaultQuality'] as String?),
      defaultOcrLanguage: OcrLanguage.fromCode(
        json['defaultOcrLanguage'] as String?,
      ),
      autoEdgeDetect: json['autoEdgeDetect'] as bool? ?? true,
      autoSaveToGallery: json['autoSaveToGallery'] as bool? ?? false,
    );
  }

  final AppThemeMode themeMode;
  final String localeCode;
  final ScanQuality defaultQuality;
  final OcrLanguage defaultOcrLanguage;
  final bool autoEdgeDetect;
  final bool autoSaveToGallery;

  Locale get locale => Locale(localeCode);
  bool get isRtl => localeCode == 'ur';

  AppSettings copyWith({
    AppThemeMode? themeMode,
    String? localeCode,
    ScanQuality? defaultQuality,
    OcrLanguage? defaultOcrLanguage,
    bool? autoEdgeDetect,
    bool? autoSaveToGallery,
  }) {
    return AppSettings(
      themeMode: themeMode ?? this.themeMode,
      localeCode: localeCode ?? this.localeCode,
      defaultQuality: defaultQuality ?? this.defaultQuality,
      defaultOcrLanguage: defaultOcrLanguage ?? this.defaultOcrLanguage,
      autoEdgeDetect: autoEdgeDetect ?? this.autoEdgeDetect,
      autoSaveToGallery: autoSaveToGallery ?? this.autoSaveToGallery,
    );
  }

  Map<String, dynamic> toJson() => {
    'themeMode': themeMode.name,
    'localeCode': localeCode,
    'defaultQuality': defaultQuality.name,
    'defaultOcrLanguage': defaultOcrLanguage.tessCode,
    'autoEdgeDetect': autoEdgeDetect,
    'autoSaveToGallery': autoSaveToGallery,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettings &&
          themeMode == other.themeMode &&
          localeCode == other.localeCode &&
          defaultQuality == other.defaultQuality &&
          defaultOcrLanguage == other.defaultOcrLanguage &&
          autoEdgeDetect == other.autoEdgeDetect &&
          autoSaveToGallery == other.autoSaveToGallery;

  @override
  int get hashCode => Object.hash(
    themeMode,
    localeCode,
    defaultQuality,
    defaultOcrLanguage,
    autoEdgeDetect,
    autoSaveToGallery,
  );
}
