package com.scanit.app

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var ocrChannel: TesseractOcrChannel? = null
    private var exportChannel: PublicExportChannel? = null
    private var openWithChannel: OpenWithChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ocrChannel = TesseractOcrChannel.registerWith(flutterEngine, applicationContext)
        exportChannel = PublicExportChannel.registerWith(flutterEngine, applicationContext)
        openWithChannel = OpenWithChannel.registerWith(flutterEngine, applicationContext).also {
            it.setInitialIntent(intent)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        openWithChannel?.onNewIntent(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        ocrChannel?.dispose()
        ocrChannel = null
        exportChannel?.dispose()
        exportChannel = null
        openWithChannel?.dispose()
        openWithChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }
}
