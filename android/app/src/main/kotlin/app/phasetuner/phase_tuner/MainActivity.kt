package app.phasetuner.phase_tuner

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.phasetuner/updates")
            .setMethodCallHandler { call, result ->
                val path = call.argument<String>("path")
                if (call.method == "install" && path != null) {
                    Updater.install(this, path, result)
                } else {
                    result.notImplemented()
                }
            }
    }
}
