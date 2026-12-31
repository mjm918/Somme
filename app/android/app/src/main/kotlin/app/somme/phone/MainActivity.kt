package app.somme.phone

import android.content.Context
import android.os.Build
import android.os.Bundle
import android.system.Os
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        Keys.begin(this)
        // What the core asks a system for, and Android tells apps another way:
        // where its data goes, and what the phone is called.
        Os.setenv("HOME", filesDir.path, true)
        Os.setenv("TMPDIR", cacheDir.path, true)
        Os.setenv("SOMME_DEVICE_NAME", "Phone", false)
        begin(applicationContext, Keys::class.java)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "somme/phone").setMethodCallHandler { call, result ->
            when (call.method) {
                "biometry" -> result.success(Keys.biometry())
                "confirm" -> Keys.confirm(this, call.arguments as? String ?: "") { yes -> result.success(yes) }
                // The colour of the wallpaper, from which Somme makes the rest.
                "wallpaper" -> result.success(if (Build.VERSION.SDK_INT >= 31) getColor(android.R.color.system_accent1_500) else null)
                else -> result.notImplemented()
            }
        }
    }

    /** Hands the core this app, to check certificates, and the place for its keys. */
    private external fun begin(app: Context, keys: Class<Keys>)

    private companion object {
        init {
            System.loadLibrary("rust_lib_somme")
        }
    }
}
