package dev.scap3sh4rk.rivero

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FragmentActivity is required by the biometric prompt (local_auth).
class MainActivity : FlutterFragmentActivity() {
    private var channel: MethodChannel? = null

    companion object {
        /** True while Rivero is on screen (no capture notifications then). */
        @Volatile
        var isForeground = false
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        rememberOpenRequest(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        rememberOpenRequest(intent)
        // Rivero was already running: process captures and open that one.
        RiveroNotificationListener.onQueued?.invoke()
    }

    /** "Open Rivero" on a capture notification: show that payment once open.
     *  A launcher shortcut or the widget's Log button: open that tab. */
    private fun rememberOpenRequest(intent: Intent?) {
        when (intent?.action) {
            RiveroWidget.ACTION_LOG -> CaptureNotifier.setOpenTab(this, "log")
            "dev.scap3sh4rk.rivero.action.SCAN" -> CaptureNotifier.setOpenTab(this, "scan")
            "dev.scap3sh4rk.rivero.action.ACTIVITY" -> CaptureNotifier.setOpenTab(this, "activity")
        }
        val id = intent?.getStringExtra(CaptureNotifier.EXTRA_ID) ?: return
        CaptureNotifier.setOpenRequest(this, id)
        CaptureNotifier.cancel(this, id)
        intent.removeExtra(CaptureNotifier.EXTRA_ID)
    }

    override fun onResume() {
        super.onResume()
        isForeground = true
        // After an update some phones leave the listener disconnected.
        RiveroNotificationListener.reconnect(this)
    }

    override fun onPause() {
        isForeground = false
        super.onPause()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rivero/notifications")
        channel = ch
        RiveroNotificationListener.onQueued = { ch.invokeMethod("queued", null) }
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "isEnabled" -> result.success(listenerEnabled())
                "openSettings" -> {
                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                    result.success(null)
                }
                "drain" -> synchronized(RiveroNotificationListener.LOCK) {
                    val json = CaptureQueue.read(this).toString()
                    CaptureQueue.clear(this)
                    result.success(json)
                }
                // The UPI app the user pays with most: its notifications are always read.
                "setPrimaryApp" -> {
                    RiveroNotificationListener.setPrimaryApp(this, call.argument<String>("package"))
                    result.success(null)
                }
                "diagnostics" -> result.success(Diagnostics.read(this))
                "popupHealth" -> result.success(CaptureNotifier.health(this).toString())
                "openPopupSettings" -> {
                    // Rivero's notification page, where pop-ups are allowed.
                    val i = if (Build.VERSION.SDK_INT >= 26) {
                        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
                            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                    } else {
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                            .setData(android.net.Uri.parse("package:$packageName"))
                    }
                    startActivity(i)
                    result.success(null)
                }
                // A PDF statement's text, read off the main thread.
                "pdfText" -> {
                    val path = call.argument<String>("path") ?: ""
                    val password = call.argument<String>("password")
                    Thread {
                        val out = PdfText.extract(this, path, password)
                        runOnUiThread { result.success(out) }
                    }.start()
                }
                "scheduleReminders" -> {
                    Reminders.schedule(this, call.argument<String>("json") ?: "[]")
                    result.success(null)
                }
                // Battery savers stop notification listeners; capture needs
                // Rivero to be "Unrestricted".
                "batteryUnrestricted" -> {
                    val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                    result.success(pm.isIgnoringBatteryOptimizations(packageName))
                }
                "openBatterySettings" -> {
                    // The app's own page, where Battery > Unrestricted lives.
                    startActivity(
                        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                            .setData(android.net.Uri.parse("package:$packageName")),
                    )
                    result.success(null)
                }
                // Choices made in the notification popup, and "Open Rivero" taps.
                "takeDecisions" -> result.success(CaptureNotifier.takeDecisions(this))
                "takeOpenRequest" -> result.success(CaptureNotifier.takeOpenRequest(this))
                "takeOpenTab" -> result.success(CaptureNotifier.takeOpenTab(this))
                "updateWidget" -> {
                    RiveroWidget.update(
                        this,
                        call.argument<String>("amount") ?: "—",
                        call.argument<String>("caption") ?: "",
                    )
                    result.success(null)
                }
                "setCategories" -> {
                    CaptureNotifier.setCategories(this, call.argument<List<String>>("names") ?: emptyList())
                    result.success(null)
                }
                "setAccounts" -> {
                    CaptureNotifier.setAccounts(this, call.argument<String>("json") ?: "[]")
                    result.success(null)
                }
                // Capture notifications need this permission on Android 13+.
                "askNotifyPermission" -> {
                    if (Build.VERSION.SDK_INT >= 33 &&
                        checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
                        PackageManager.PERMISSION_GRANTED
                    ) {
                        requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 42)
                    }
                    result.success(null)
                }
                // UPI apps installed on this phone: apps that can open upi://pay.
                "upiApps" -> result.success(installedUpiApps())
                // May Rivero read notifications Android thinks are sensitive
                // (Android 15+)? "allowed", "hidden" or "unknown".
                "sensitiveAccess" -> result.success(sensitiveAccess())
                // The installed build number (Android version code).
                "appBuild" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    @Suppress("DEPRECATION")
                    result.success(if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong())
                }
                // Opens Android's installer on a downloaded update (in cache/updates).
                "installApk" -> result.success(installApk(call.argument<String>("path") ?: ""))
                // The installed version, for Settings > About.
                "appVersion" -> {
                    val info = packageManager.getPackageInfo(packageName, 0)
                    @Suppress("DEPRECATION")
                    val code = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                    result.success("${info.versionName} ($code)")
                }
                // "Delete all data": nothing captured may survive it.
                "clearQueue" -> synchronized(RiveroNotificationListener.LOCK) {
                    CaptureQueue.clear(this)
                    Seen.clear(this)
                    Diagnostics.clear(this)
                    CaptureNotifier.clear(this)
                    Reminders.clear(this)
                    RiveroWidget.clear(this)
                    result.success(null)
                }
                // Blocks screenshots and blanks the recent-apps preview.
                "setSecure" -> {
                    val on = call.argument<Boolean>("on") == true
                    if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                "postTest" -> result.success(
                    postTestNotification(
                        call.argument<String>("title") ?: "Bank",
                        call.argument<String>("body") ?: "",
                    ),
                )
                else -> result.notImplemented()
            }
        }
    }

    /** Android 15+ hides sensitive notification text from apps unless this
     *  app op is allowed (it can only be granted from a computer, with adb).
     *  Older Android versions do not hide it. */
    private fun sensitiveAccess(): String {
        if (Build.VERSION.SDK_INT < 35) return "allowed"
        return try {
            val ops = getSystemService(android.app.AppOpsManager::class.java)
            when (ops.unsafeCheckOpNoThrow(
                "android:receive_sensitive_notifications",
                applicationInfo.uid,
                packageName,
            )) {
                android.app.AppOpsManager.MODE_ALLOWED -> "allowed"
                else -> "hidden"
            }
        } catch (_: Exception) {
            "unknown"
        }
    }

    /** "started", "permission" (the user must allow installs from Rivero
     *  first; that settings page is opened) or "missing". */
    private fun installApk(path: String): String {
        val file = java.io.File(path)
        val updates = java.io.File(cacheDir, "updates")
        if (!file.isFile || file.parentFile?.canonicalPath != updates.canonicalPath) return "missing"
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            startActivity(
                Intent(android.provider.Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES)
                    .setData(android.net.Uri.parse("package:$packageName")),
            )
            return "permission"
        }
        val uri = androidx.core.content.FileProvider.getUriForFile(this, "$packageName.updates", file)
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK),
        )
        return "started"
    }

    override fun onDestroy() {
        RiveroNotificationListener.onQueued = null
        channel = null
        super.onDestroy()
    }

    /** UPI and wallet apps commonly used in India: found by package even when they
     *  do not answer a plain upi://pay request. */
    private val knownUpiPackages = listOf(
        "com.google.android.apps.nbu.paisa.user",
        "com.phonepe.app",
        "net.one97.paytm",
        "in.org.npci.upiapp",
        "com.dreamplug.androidapp",
        "in.amazon.mShop.android.shopping",
        "com.sbi.lotusintouch",
        "com.sbi.SBIFreedomPlus",
        "indwin.c3.shareapp",
        "com.samsung.android.spay",
        "com.samsung.android.spaylite",
        "com.csam.icici.bank.imobile",
        "com.snapwork.hdfc",
        "com.enstage.wibmo.hdfc",
        "com.axis.mobile",
        "com.msf.kopl",
        "com.naviapp",
        "com.mobikwik_new",
        "com.freecharge.android",
        "com.epifi.paisa",
        "money.jupiter",
        "com.myairtelapp",
        "com.google.android.apps.walletnfcrel",
    )

    /** [{package, label}] for every installed UPI-capable app: apps that can open
     *  upi://pay, plus well-known UPI and wallet apps that are installed. */
    private fun installedUpiApps(): List<Map<String, String>> {
        val found = linkedMapOf<String, String>()
        val probe = Intent(Intent.ACTION_VIEW, android.net.Uri.parse("upi://pay?pa=test@upi&pn=Test&cu=INR"))
        val infos = if (Build.VERSION.SDK_INT >= 33) {
            packageManager.queryIntentActivities(
                probe,
                PackageManager.ResolveInfoFlags.of(PackageManager.MATCH_ALL.toLong()),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.queryIntentActivities(probe, PackageManager.MATCH_ALL)
        }
        for (info in infos) {
            found[info.activityInfo.packageName] = info.loadLabel(packageManager).toString()
        }
        for (pkg in knownUpiPackages) {
            if (found.containsKey(pkg)) continue
            try {
                val app = packageManager.getApplicationInfo(pkg, 0)
                found[pkg] = packageManager.getApplicationLabel(app).toString()
            } catch (_: PackageManager.NameNotFoundException) {
                // not installed
            }
        }
        return found
            .filterKeys { it != packageName }
            .map { mapOf("package" to it.key, "label" to it.value) }
            .sortedBy { (it["label"] ?: "").lowercase() }
    }

    private fun listenerEnabled(): Boolean {
        val me = ComponentName(this, RiveroNotificationListener::class.java).flattenToString()
        val enabled = Settings.Secure.getString(contentResolver, "enabled_notification_listeners")
        return enabled?.contains(me) == true
    }

    /** Posts a bank-style notification that the listener will capture.
     *  Returns "posted", "no_access" or "no_permission". */
    private fun postTestNotification(title: String, body: String): String {
        if (!listenerEnabled()) return "no_access"
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 41)
            return "no_permission"
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "rivero_test"
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(channelId, "Capture test", NotificationManager.IMPORTANCE_DEFAULT),
            )
        }
        val extras = Bundle().apply { putBoolean(RiveroNotificationListener.EXTRA_TEST, true) }
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, channelId) else Notification.Builder(this)
        // Tapping the fake alert (if it is still there) just opens Rivero;
        // normally it is replaced at once by the real "add it" notification.
        val open = android.app.PendingIntent.getActivity(
            this,
            41,
            Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = builder
            .setSmallIcon(applicationInfo.icon)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setContentIntent(open)
            .setAutoCancel(true)
            .addExtras(extras)
            .build()
        manager.notify((System.currentTimeMillis() % 100000).toInt(), notification)
        return "posted"
    }
}
