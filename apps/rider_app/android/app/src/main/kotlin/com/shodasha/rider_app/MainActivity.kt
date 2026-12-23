package com.shodasha.rider_app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var pendingBgResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "shodasha/rider_location_settings"
        ).setMethodCallHandler { call, result ->
            if (call.method == "requestAlwaysLocation") {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    result.success(true)
                    return@setMethodCallHandler
                }
                val alreadyGranted = ContextCompat.checkSelfPermission(
                    this,
                    Manifest.permission.ACCESS_BACKGROUND_LOCATION
                ) == PackageManager.PERMISSION_GRANTED
                if (alreadyGranted) {
                    result.success(true)
                    return@setMethodCallHandler
                }
                pendingBgResult?.success(false)
                pendingBgResult = result
                try {
                    ActivityCompat.requestPermissions(
                        this,
                        arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION),
                        BG_LOC_REQ_CODE
                    )
                } catch (_: Exception) {
                    pendingBgResult = null
                    result.error("REQUEST_FAILED", "Could not open location permission", null)
                }
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == BG_LOC_REQ_CODE) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            pendingBgResult?.success(granted)
            pendingBgResult = null
        }
    }

    companion object {
        private const val BG_LOC_REQ_CODE = 4401
    }
}
