package io.github.simonchung.thoughts_aloud

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

class CloudNetwork(context: Context, messenger: BinaryMessenger) {
    private val manager = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val prefs = context.getSharedPreferences("cloud-network", Context.MODE_PRIVATE)
    private val channel = MethodChannel(messenger, "io.github.simonchung.thoughts_aloud/network")
    private val main = Handler(Looper.getMainLooper())
    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = changed()
        override fun onLost(network: Network) = changed()
        override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) = changed()
    }

    init {
        manager.registerDefaultNetworkCallback(callback)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "route" -> result.success(route())
                "readMobileData" -> result.success(prefs.getBoolean("allowMobileData", false))
                "setMobileData" -> {
                    if (prefs.edit().putBoolean("allowMobileData", call.arguments as Boolean).commit()) {
                        result.success(null)
                    } else result.error("storage", "Could not save mobile data preference", null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun route(): String {
        val caps = manager.getNetworkCapabilities(manager.activeNetwork) ?: return "offline"
        return when {
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> "offline"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> "cellular"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> "wifi"
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> "ethernet"
            else -> "other"
        }
    }

    private fun changed() {
        main.post { channel.invokeMethod("routeChanged", route()) }
    }

    fun close() {
        manager.unregisterNetworkCallback(callback)
        main.removeCallbacksAndMessages(null)
        channel.setMethodCallHandler(null)
    }
}
