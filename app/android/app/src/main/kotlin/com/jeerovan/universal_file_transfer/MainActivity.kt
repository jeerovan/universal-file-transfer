package com.jeerovan.universal_file_transfer

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address

class ReceivedFileProvider : FileProvider()

class MainActivity : FlutterActivity() {
    private val documents = DocumentPicker(this)
    private val downloads = Downloads(this)
    private var multicast: WifiManager.MulticastLock? = null

    // The default network can be cellular when a LAN has no internet.
    @Suppress("DEPRECATION")
    private fun lanLinks(): List<String> {
        val manager = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val links = mutableListOf<String>()
        for (network in manager.allNetworks) {
            val caps = manager.getNetworkCapabilities(network) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) continue
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                !caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) continue
            val addresses = manager.getLinkProperties(network)?.linkAddresses ?: continue
            for (local in addresses) {
                if (local.address is Inet4Address && local.address.isSiteLocalAddress) {
                    links.add("${local.address.hostAddress}/${local.prefixLength}")
                }
            }
        }
        return links
    }

    private fun listen(enabled: Boolean) {
        if (enabled && multicast == null) {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                ?: return
            multicast = wifi.createMulticastLock("uft-discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
        } else if (!enabled) {
            multicast?.let { if (it.isHeld) it.release() }
            multicast = null
        }
    }

    private fun openReceivedFile(path: String): Boolean {
        return try {
            val file = File(path)
            val uri = FileProvider.getUriForFile(this, "$packageName.received", file)
            val type = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase())
            startActivity(Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, type ?: "application/octet-stream")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            })
            true
        } catch (_: RuntimeException) {
            // No viewer, missing grant or file outside the received folder.
            false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.jeerovan.uft/files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "downloads" -> downloads.directory(result)
                    "galleryDirectory" -> downloads.gallery(call, result)
                    "scan" -> downloads.scan(call.arguments as String, result)
                    "choose" -> documents.open(call, result, flutterEngine.dartExecutor.binaryMessenger)
                    "cancelPick" -> {
                        documents.cancel(call.arguments as String)
                        result.success(null)
                    }
                    "open" -> result.success(openReceivedFile(call.arguments as String))
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.jeerovan.uft/wifi")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "links" -> result.success(lanLinks())
                    "listen" -> {
                        listen(call.arguments == true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Forward the platform document picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!documents.handle(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int, permissions: Array<out String>, grantResults: IntArray
    ) {
        if (!downloads.permissionResult(requestCode)) {
            super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        }
    }

    override fun onDestroy() {
        documents.dispose()
        downloads.dispose()
        listen(false)
        super.onDestroy()
    }
}
