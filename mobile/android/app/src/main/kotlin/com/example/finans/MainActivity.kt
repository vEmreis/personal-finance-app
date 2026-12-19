package com.example.finans

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.Intent
import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

private const val SAVE_CSV = 1
private const val NOTIFICATIONS = 2

class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null
    private var text = ""
    private var pendingPermission: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finans/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "saveCsv" -> saveCsv(call.argument("name")!!, call.argument("text")!!, result)
                "requestNotifications" -> requestNotifications(result)
                "setReminders" -> {
                    setReminders(this, call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun notificationsAllowed() = getSystemService(NotificationManager::class.java).areNotificationsEnabled()

    private fun requestNotifications(result: MethodChannel.Result) {
        if (notificationsAllowed() || Build.VERSION.SDK_INT < 33) {
            result.success(notificationsAllowed())
            return
        }
        pendingPermission = result
        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATIONS) return
        pendingPermission?.success(notificationsAllowed())
        pendingPermission = null
    }

    /** Android'in "farklı kaydet" ekranını açar; depolama izni gerekmez. */
    private fun saveCsv(name: String, content: String, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("text/csv")
            .putExtra(Intent.EXTRA_TITLE, name)
        try {
            startActivityForResult(intent, SAVE_CSV)
            text = content
            pending = result
        } catch (e: Exception) {
            result.error("save", e.message, null)
        }
    }

    @Deprecated("FlutterActivity yeni sonuç API'sini desteklemiyor")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE_CSV) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result?.success(false) // kullanıcı vazgeçti
            return
        }
        try {
            contentResolver.openOutputStream(uri, "wt")!!.use { it.write(text.toByteArray()) }
            result?.success(true)
        } catch (e: Exception) {
            result?.error("save", e.message, null)
        }
    }
}
