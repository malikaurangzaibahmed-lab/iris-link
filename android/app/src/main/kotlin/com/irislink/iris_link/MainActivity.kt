package com.irislink.iris_link

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.irislink/companion"
        private const val REQ_PERMISSIONS = 4761
        private const val NOTIF_CHANNEL_ID = "iris_link_sync"
    }

    private var pendingPermResult: MethodChannel.Result? = null
    private var nextNotifId: Int = 1001
    private var methodChannel: MethodChannel? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        ensureNotificationChannel()
        registerNetworkWatcher()

        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPermissionsStatus" -> {
                        result.success(buildPermissionStatus())
                    }
                    "requestCompanionPermissions" -> {
                        requestAllPermissions(result)
                    }
                    "openAppSettings" -> {
                        val intent = Intent(
                            Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                            Uri.fromParts("package", packageName, null)
                        )
                        startActivity(intent)
                        result.success(true)
                    }
                    "showSyncNotification" -> {
                        val title = call.argument<String>("title") ?: "Capture received"
                        val body = call.argument<String>("body") ?: "Synced from Windows"
                        result.success(postNotification(title, body))
                    }
                    "shareContent" -> {
                        val text = call.argument<String>("text") ?: ""
                        val subject = call.argument<String>("subject")
                        val imagePath = call.argument<String>("imagePath")
                        result.success(launchShareSheet(text, subject, imagePath))
                    }
                    "setMulticastLock" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        result.success(setMulticastLockEnabled(enabled))
                    }
                    "getDeviceDisplayName" -> {
                        result.success(resolveDeviceDisplayName())
                    }
                    "getLocalNetworkInfo" -> {
                        result.success(collectLocalNetworkInfo())
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        unregisterNetworkWatcher()
        setMulticastLockEnabled(false)
        super.onDestroy()
    }

    private fun setMulticastLockEnabled(enabled: Boolean): Boolean {
        return try {
            if (enabled) {
                val wm = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                if (wm != null) {
                    if (multicastLock == null) {
                        multicastLock = wm.createMulticastLock("iris_link_discovery").apply {
                            setReferenceCounted(false)
                        }
                    }
                    if (multicastLock?.isHeld == false) {
                        multicastLock?.acquire()
                    }
                }
            } else {
                if (multicastLock?.isHeld == true) {
                    multicastLock?.release()
                }
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun resolveDeviceDisplayName(): String {
        val mfg = Build.MANUFACTURER?.trim().orEmpty()
        val model = Build.MODEL?.trim().orEmpty()
        if (model.isEmpty()) return mfg.ifEmpty { "Android Companion" }
        val combined = if (mfg.isNotEmpty() && !model.startsWith(mfg, ignoreCase = true)) {
            "$mfg $model"
        } else {
            model
        }
        return combined.replaceFirstChar {
            if (it.isLowerCase()) it.titlecase() else it.toString()
        }
    }

    private fun collectLocalNetworkInfo(): Map<String, List<String>> {
        val broadcasts = linkedSetOf<String>()
        val localIps = linkedSetOf<String>()
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces != null && interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp || iface.isLoopback) continue
                for (ia in iface.interfaceAddresses) {
                    val addr = ia.address
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress
                        if (!ip.isNullOrBlank() && !ip.startsWith("169.254.")) {
                            localIps.add(ip)
                        }
                        val bcast = ia.broadcast?.hostAddress
                        if (!bcast.isNullOrBlank() && bcast != "0.0.0.0") {
                            broadcasts.add(bcast)
                        }
                    }
                }
            }
        } catch (_: Throwable) {
        }
        return mapOf(
            "broadcasts" to broadcasts.toList(),
            "localIps" to localIps.toList(),
        )
    }

    private fun registerNetworkWatcher() {
        if (networkCallback != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        try {
            val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                ?: return
            val cb = object : ConnectivityManager.NetworkCallback() {
                private fun emitChanged() {
                    mainHandler.post {
                        methodChannel?.invokeMethod("onNetworkChanged", null)
                    }
                }
                override fun onAvailable(network: Network) = emitChanged()
                override fun onLost(network: Network) = emitChanged()
                override fun onCapabilitiesChanged(network: Network, nc: NetworkCapabilities) = emitChanged()
                override fun onLinkPropertiesChanged(network: Network, lp: LinkProperties) = emitChanged()
            }
            cm.registerDefaultNetworkCallback(cb)
            networkCallback = cb
        } catch (_: Throwable) {
        }
    }

    private fun unregisterNetworkWatcher() {
        val cb = networkCallback ?: return
        networkCallback = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            try {
                val cm = applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                cm?.unregisterNetworkCallback(cb)
            } catch (_: Throwable) {
            }
        }
    }

    private fun isPermissionGranted(perm: String): Boolean {
        return checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED
    }

    private fun buildPermissionStatus(): Map<String, Any> {
        val notifGranted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            isPermissionGranted(Manifest.permission.POST_NOTIFICATIONS)
        } else {
            true
        }
        val cameraGranted = isPermissionGranted(Manifest.permission.CAMERA)
        return mapOf(
            "notifications" to notifGranted,
            "camera" to cameraGranted,
            "sdkInt" to Build.VERSION.SDK_INT,
        )
    }

    private fun requestAllPermissions(result: MethodChannel.Result) {
        val needed = mutableListOf<String>()
        if (!isPermissionGranted(Manifest.permission.CAMERA)) {
            needed.add(Manifest.permission.CAMERA)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !isPermissionGranted(Manifest.permission.POST_NOTIFICATIONS)
        ) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (needed.isEmpty()) {
            result.success(buildPermissionStatus())
            return
        }
        pendingPermResult?.success(buildPermissionStatus())
        pendingPermResult = result
        requestPermissions(needed.toTypedArray(), REQ_PERMISSIONS)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERMISSIONS) {
            pendingPermResult?.success(buildPermissionStatus())
            pendingPermResult = null
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val existing = manager.getNotificationChannel(NOTIF_CHANNEL_ID)
            if (existing == null) {
                val channel = NotificationChannel(
                    NOTIF_CHANNEL_ID,
                    "Captured Questions & Sync",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Real-time notifications when Windows streams captures to mobile."
                    enableVibration(true)
                }
                manager.createNotificationChannel(channel)
            }
        }
    }

    private fun postNotification(title: String, body: String): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            !isPermissionGranted(Manifest.permission.POST_NOTIFICATIONS)
        ) {
            return false
        }
        ensureNotificationChannel()
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val pi = PendingIntent.getActivity(this, 0, openIntent, pendingFlags)

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, NOTIF_CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        builder.setSmallIcon(R.drawable.ic_stat_iris)
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setContentIntent(pi)

        manager.notify(nextNotifId++, builder.build())
        return true
    }

    private fun launchShareSheet(text: String, subject: String?, imagePath: String?): Boolean {
        return try {
            val sendIntent = Intent(Intent.ACTION_SEND)
            val resolvedFile = imagePath
                ?.takeIf { it.isNotBlank() }
                ?.let { File(it) }
                ?.takeIf { it.exists() && it.canRead() }

            if (resolvedFile != null) {
                val safeFile = prepareShareableFile(resolvedFile)
                val uri = FileProvider.getUriForFile(
                    this,
                    "$packageName.fileprovider",
                    safeFile
                )
                sendIntent.type = "image/*"
                sendIntent.putExtra(Intent.EXTRA_STREAM, uri)
                sendIntent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } else {
                sendIntent.type = "text/plain"
            }

            if (text.isNotBlank()) {
                sendIntent.putExtra(Intent.EXTRA_TEXT, text)
            }
            if (!subject.isNullOrBlank()) {
                sendIntent.putExtra(Intent.EXTRA_SUBJECT, subject)
            }

            val chooser = Intent.createChooser(sendIntent, subject ?: "Share via IRIS Link")
            startActivity(chooser)
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun prepareShareableFile(source: File): File {
        val canonicalCache = cacheDir.canonicalPath
        val canonicalFiles = filesDir.canonicalPath
        val canonicalSource = source.canonicalPath
        if (canonicalSource.startsWith(canonicalCache) || canonicalSource.startsWith(canonicalFiles)) {
            return source
        }
        val shareDir = File(cacheDir, "iris_share").apply { mkdirs() }
        val target = File(shareDir, source.name)
        source.copyTo(target, overwrite = true)
        return target
    }
}
