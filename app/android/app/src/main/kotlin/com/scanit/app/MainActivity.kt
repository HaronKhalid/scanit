package com.scanit.app

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var ocrChannel: TesseractOcrChannel? = null
    private var exportChannel: PublicExportChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ocrChannel = TesseractOcrChannel.registerWith(flutterEngine, applicationContext)
        exportChannel = PublicExportChannel.registerWith(flutterEngine, applicationContext)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ocrChannel?.dispose()
        ocrChannel = null
        exportChannel?.dispose()
        exportChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
