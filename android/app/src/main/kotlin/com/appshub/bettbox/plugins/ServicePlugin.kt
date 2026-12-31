package com.appshub.bettbox.plugins

import android.os.Handler
import android.os.Looper
import android.util.Log
import com.appshub.bettbox.ColdStart
import com.appshub.bettbox.GlobalState
import com.appshub.bettbox.RunState
import com.appshub.bettbox.models.VpnOptions
import com.google.gson.Gson
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.CopyOnWriteArrayList

class ServicePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {

    private lateinit var channel: MethodChannel

    companion object {
        private val activeChannels = CopyOnWriteArrayList<MethodChannel>()
        private val mainHandler = Handler(Looper.getMainLooper())
        private val gson = Gson()
        private const val TAG = "ServicePlugin"

        private fun notify(method: String, arguments: Any? = null) {
            mainHandler.post {
                activeChannels.forEach { ch ->
                    runCatching { ch.invokeMethod(method, arguments) }
                        .onFailure { Log.e(TAG, "$method notify error: ${it.message}") }
                }
            }
        }

        fun appWarn(tag: String, message: String) {
            Log.w(tag, message)
            notify("log", mapOf("level" to "warn", "message" to message))
        }

        fun appError(tag: String, message: String) {
            Log.e(tag, message)
            notify("log", mapOf("level" to "error", "message" to message))
        }

        fun notifyNetworkChanged() = notify("networkChanged")
        fun notifyBackendBlocked() = notify("backendBlocked")
        fun notifyVpnStartFailed() = notify("vpnStartFailed")
        fun notifyScreenStateChanged(isOn: Boolean) = notify("screenStateChanged", isOn)
        fun notifyRunStateChanged(state: RunState) {
            mainHandler.post {
                activeChannels.forEach { ch ->
                    runCatching { ch.invokeMethod("runStateChanged", state.name) }
                        .onFailure { Log.e(TAG, "runStateChanged notify error: ${it.message}") }
                }
            }
        }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, "service").apply {
            setMethodCallHandler(this@ServicePlugin)
        }
        activeChannels.add(channel)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        activeChannels.remove(channel)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "usesPackagedBackend" -> result.success(PackagedBackend.external)
            "backendProxyGroups" -> {
                Thread {
                    runCatching { PackagedBackend.proxyGroupsPayload() }
                        .onSuccess { value -> mainHandler.post { result.success(value) } }
                        .onFailure { err ->
                            mainHandler.post { result.error("BACKEND_PROXY", err.message ?: "读取内核节点列表失败", null) }
                        }
                }.start()
            }
            "backendSelectProxy" -> {
                val group = call.argument<String>("group").orEmpty()
                val proxy = call.argument<String>("proxy").orEmpty()
                Thread {
                    runCatching { PackagedBackend.selectProxy(group, proxy) }
                        .onSuccess { ok -> mainHandler.post { result.success(ok) } }
                        .onFailure { err ->
                            mainHandler.post { result.error("BACKEND_SELECT", err.message ?: "切换内核节点失败", null) }
                        }
                }.start()
            }
            "backendTestDelay" -> {
                val proxy = call.argument<String>("proxy").orEmpty()
                val url = call.argument<String>("url").orEmpty()
                val timeoutMs = call.argument<Int>("timeoutMs") ?: 5000
                Thread {
                    runCatching { PackagedBackend.testDelay(proxy, url, timeoutMs) }
                        .onSuccess { delay -> mainHandler.post { result.success(delay) } }
                        .onFailure { mainHandler.post { result.success(-1) } }
                }.start()
            }
            "backendGetMode" -> {
                Thread {
                    runCatching { PackagedBackend.getMode() }
                        .onSuccess { mode -> mainHandler.post { result.success(mode) } }
                        .onFailure { mainHandler.post { result.success("") } }
                }.start()
            }
            "backendPatchMode" -> {
                val mode = call.argument<String>("mode").orEmpty()
                Thread {
                    runCatching { PackagedBackend.patchMode(mode) }
                        .onSuccess { ok -> mainHandler.post { result.success(ok) } }
                        .onFailure { mainHandler.post { result.success(false) } }
                }.start()
            }
            "backendProviders" -> {
                Thread {
                    runCatching { PackagedBackend.providersPayload() }
                        .onSuccess { value -> mainHandler.post { result.success(value) } }
                        .onFailure { mainHandler.post { result.success(emptyMap<String, Any>()) } }
                }.start()
            }
            "backendUpdateProvider" -> {
                val name = call.argument<String>("name").orEmpty()
                val type = call.argument<String>("type").orEmpty()
                Thread {
                    runCatching { PackagedBackend.updateProvider(name, type) }
                        .onSuccess { msg -> mainHandler.post { result.success(msg) } }
                        .onFailure { err -> mainHandler.post { result.success(err.message ?: "更新提供者失败") } }
                }.start()
            }
            "packagedCores", "selectPackagedCore" -> {
                val kind = call.argument<String>("kind")
                val source = call.argument<String>("source").orEmpty()
                Thread {
                    runCatching {
                        if (call.method == "selectPackagedCore") VpnPlugin.selectBackend(requireNotNull(kind), source)
                        PackagedBackend.inventory()
                    }.onSuccess { value -> mainHandler.post { result.success(value) } }
                     .onFailure { err ->
                        val raw = err.message?.trim().orEmpty()
                        val safe = raw
                            .replace(Regex("https?://\\S+"), "<url>")
                            .replace(Regex("(?i)(password|secret|token|key|uuid)\\s*[:=]\\s*\\S+"), "$1=<redacted>")
                            .take(300)
                        val msg = safe.takeIf { it.isNotEmpty() }
                            ?: "内核校验或启动失败，请检查配置与 VPN 状态。"
                        mainHandler.post { result.error("BACKEND", msg, null) }
                    }
                }.start()
            }
            "startVpn" -> handleStartVpn(call, result)
            "stopVpn" -> {
                VpnPlugin.handleStop(force = true)
                result.success(true)
            }
            "isSmartStopped" -> result.success(GlobalState.isSmartStopped)
            "requestSmartAutoStopCheck" -> {
                VpnPlugin.requestSmartAutoStopCheck()
                result.success(true)
            }
            "getLocalIpAddresses" -> result.success(VpnPlugin.getLocalIpAddresses())
            "getLocalGateways" -> result.success(VpnPlugin.getLocalGateways())
            "getNetworkInfo" -> result.success(VpnPlugin.getNetworkInfo())
            "getCurrentDns" -> result.success(VpnPlugin.getCurrentDns())
            "requestNotificationsPermission" -> {
                GlobalState.getCurrentAppPlugin()?.requestNotificationsPermission()
                result.success(true)
            }
            "syncColdStart" -> {
                ColdStart.save(
                    call.argument<String>("data") ?: "",
                    call.argument<String>("scriptProfile"),
                    call.argument<String>("scriptPath"),
                )
                result.success(true)
            }
            "coldStartReady" -> {
                ColdStart.onBuilt()
                result.success(true)
            }
            "status" -> result.success(GlobalState.currentRunState == RunState.START && VpnPlugin.ready)
            "updateNotificationSpeed" -> {
                VpnPlugin.handleUpdateNotificationSpeed(
                    call.argument<String>("profileName") ?: "",
                    call.argument<String>("speedInfo") ?: ""
                )
                result.success(true)
            }
            "restoreNotification" -> {
                GlobalState.isSpeedNotificationEnabled = false
                VpnPlugin.restoreNotification()
                result.success(true)
            }
            "setHighPriorityNotification" -> {
                val enabled = call.argument<Boolean>("enabled") ?: false
                VpnPlugin.setHighPriorityNotification(enabled)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    private fun handleStartVpn(call: MethodCall, result: MethodChannel.Result) {
        val data = call.argument<String>("data")
        if (data.isNullOrBlank() || data == "null") {
            result.error("INVALID_ARGUMENT", "options data is null", null)
            return
        }
        runCatching { gson.fromJson(data, VpnOptions::class.java) }
            .onSuccess { options ->
                VpnPlugin.handleStart(options)
                result.success(true)
            }
            .onFailure { result.error("PARSE_ERROR", it.message, null) }
    }
}
