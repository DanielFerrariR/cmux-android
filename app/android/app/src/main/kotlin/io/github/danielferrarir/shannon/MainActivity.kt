package io.github.danielferrarir.shannon

import android.content.Intent
import com.journeyapps.barcodescanner.ScanIntentResult
import com.journeyapps.barcodescanner.ScanOptions
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    /// The scan waiting for its result, if any.
    private var pendingScan: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // QR scanning with ZXing: it runs entirely on the phone, without
        // Google's ML Kit and its usage reporting.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "shannon/scan")
            .setMethodCallHandler { call, result ->
                if (call.method != "scanQr") return@setMethodCallHandler result.notImplemented()
                pendingScan?.success(null)
                pendingScan = result
                val options = ScanOptions()
                    .setDesiredBarcodeFormats(ScanOptions.QR_CODE)
                    .setPrompt(call.argument<String>("prompt") ?: "")
                    .setBeepEnabled(false)
                    .setOrientationLocked(false)
                startActivityForResult(options.createScanIntent(this), SCAN_REQUEST)
            }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SCAN_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val contents = ScanIntentResult.parseActivityResult(resultCode, data).contents
        pendingScan?.success(contents)
        pendingScan = null
    }

    private companion object {
        const val SCAN_REQUEST = 0x5ca4
    }
}
