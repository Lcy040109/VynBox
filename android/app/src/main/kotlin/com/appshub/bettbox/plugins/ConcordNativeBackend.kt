package com.appshub.bettbox.plugins

import android.os.Build
import android.util.Log
import com.appshub.bettbox.BettboxApplication
import com.appshub.bettbox.core.ConcordHost
import com.appshub.bettbox.core.ConcordSessionCallback
import com.appshub.bettbox.core.Core
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * In-process JNI driver for official Concord (`libconcord.so`, bins/android C ABI),
 * aligned with FlClash's proven `CoreClient` / `Engine` / `PlatformHost` JSON-RPC 2.0 protocol.
 *
 * Strictly loads PackageManager-installed `libconcord.so` from `nativeLibraryDir`
 * via `dlopen` (never spawning desktop child processes and never executing files
 * from writable storage), attaches Concord worker threads to the JVM, binds
 * `VpnService.protect` / `resolveUid` / `resolvePackage` via `concord_set_platform_host`,
 * and communicates over Concord's official JSON-RPC 2.0 session ABI.
 */
object ConcordNativeBackend {
    private const val TAG = "ConcordNative"
    private const val LIB_NAME = "libconcord.so"

    private val app get() = BettboxApplication.getAppContext()
    private val nextId = AtomicInteger(1)
    private val inflight = ConcurrentHashMap<Int, CompletableFuture<JSONObject>>()

    @Volatile private var sessionId: Long = 0L
    @Volatile private var initializedHome: String? = null
    @Volatile var isRunning: Boolean = false
        private set

    fun nativeLibFile(): File = File(app.applicationInfo.nativeLibraryDir, LIB_NAME)

    fun isAvailable(): Boolean {
        val f = nativeLibFile()
        if (!f.isFile || f.length() < 65536L) return false
        return runCatching {
            val hdr = ByteArray(20)
            f.inputStream().use { it.read(hdr) == 20 } &&
                hdr[0] == 0x7F.toByte() &&
                hdr[1] == 'E'.code.toByte() &&
                hdr[2] == 'L'.code.toByte() &&
                hdr[3] == 'F'.code.toByte() &&
                hdr[4] == 0x02.toByte() && // ELF64
                hdr[5] == 0x01.toByte() && // little-endian
                ((hdr[18].toInt() and 0xFF) or ((hdr[19].toInt() and 0xFF) shl 8)) == 183 // AArch64
        }.getOrDefault(false)
    }

    fun sha256Hex(): String {
        val f = nativeLibFile()
        if (!f.isFile) return ""
        val md = MessageDigest.getInstance("SHA-256")
        f.inputStream().buffered().use { input ->
            val buf = ByteArray(65536)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun handleMessage(payload: ByteArray): Boolean {
        runCatching {
            val text = String(payload, Charsets.UTF_8)
            val msg = JSONObject(text)
            if (msg.has("id") && !msg.isNull("id")) {
                val id = msg.optInt("id", -1)
                if (id > 0) {
                    inflight.remove(id)?.complete(msg)
                }
            }
        }.onFailure { Log.w(TAG, "Unreadable Concord JSON-RPC frame: ${it.message}") }
        return true
    }

    private fun failAllPending(reason: String) {
        val err = IllegalStateException(reason)
        val keys = inflight.keys().toList()
        for (k in keys) {
            inflight.remove(k)?.completeExceptionally(err)
        }
    }

    @Synchronized
    private fun ensureSession(homeDir: File) {
        val lib = nativeLibFile()
        check(isAvailable()) { "Android APK 尚未内置有效的 libconcord.so" }
        check(Core.concordLoad(lib.absolutePath)) { "加载 libconcord.so 失败" }
        check(Core.concordStart()) { "初始化 Concord 运行时失败" }

        if (sessionId == 0L) {
            val sid = Core.concordOpenSession(object : ConcordSessionCallback {
                override fun onMessage(payload: ByteArray): Boolean = handleMessage(payload)
            })
            check(sid != 0L) { "创建 Concord JSON-RPC 会话失败" }
            sessionId = sid
            try {
                callRpc(
                    "core.hello",
                    JSONObject()
                        .put("protocol", JSONObject().put("min", 1).put("max", 1))
                        .put("client", JSONObject().put("name", "VynBox").put("version", "1.3.0")),
                )
            } catch (e: Exception) {
                runCatching { Core.concordCloseSession(sid) }
                sessionId = 0L
                throw e
            }
        }

        homeDir.mkdirs()
        if (initializedHome != homeDir.absolutePath) {
            callRpc(
                "core.init",
                JSONObject()
                    .put("home", homeDir.absolutePath)
                    .put("sdkInt", Build.VERSION.SDK_INT),
            )
            initializedHome = homeDir.absolutePath
        }
    }

    private fun extractErrorMessage(errObj: JSONObject): String {
        val data = errObj.optJSONObject("data")
        val issues = data?.optJSONArray("issues")
        if (issues != null && issues.length() > 0) {
            val first = issues.optJSONObject(0)
            val issueMsg = first?.optString("message").orEmpty().trim()
            if (issueMsg.isNotEmpty()) {
                val line = first?.optInt("line", -1) ?: -1
                return if (line > 0) "第${line}行: $issueMsg" else issueMsg
            }
        }
        return errObj.optString("message").ifBlank { errObj.toString() }
    }

    private fun sendNotification(method: String, params: JSONObject) {
        val sid = sessionId
        if (sid == 0L) return
        val req = JSONObject()
            .put("jsonrpc", "2.0")
            .put("method", method)
            .put("params", params)
            .toString()
            .toByteArray(Charsets.UTF_8)
        Core.concordSend(sid, req)
    }

    private fun callRpc(method: String, params: JSONObject? = null, timeoutSec: Long = 20L): JSONObject {
        val sid = sessionId
        check(sid != 0L) { "Concord 会话未打开" }
        val id = nextId.getAndIncrement()
        val future = CompletableFuture<JSONObject>()
        inflight[id] = future
        val envelope = JSONObject()
            .put("jsonrpc", "2.0")
            .put("id", id)
            .put("method", method)
        if (params != null) {
            envelope.put("params", params)
        }
        val req = envelope.toString().toByteArray(Charsets.UTF_8)
        if (!Core.concordSend(sid, req)) {
            inflight.remove(id)
            runCatching { Core.concordCloseSession(sid) }
            sessionId = 0L
            initializedHome = null
            failAllPending("Concord 会话已断开")
            error("向 Concord 发送 RPC 失败：$method")
        }
        val reply = try {
            future.get(timeoutSec, TimeUnit.SECONDS)
        } catch (e: Exception) {
            inflight.remove(id)
            sendNotification("\$/cancel", JSONObject().put("id", id))
            error("Concord RPC 超时 [$method]：${e.message}")
        }
        val errObj = reply.optJSONObject("error")
        if (errObj != null) {
            val msg = extractErrorMessage(errObj)
            error("Concord [$method] 拒绝：$msg")
        }
        return reply.optJSONObject("result") ?: JSONObject()
    }

    private fun engineRunning(): Boolean {
        val sid = sessionId
        if (sid == 0L) return false
        val id = nextId.getAndIncrement()
        val future = CompletableFuture<JSONObject>()
        inflight[id] = future
        val req = JSONObject()
            .put("jsonrpc", "2.0")
            .put("id", id)
            .put("method", "engine.state")
            .put("params", JSONObject().put("credit", 0))
            .toString()
            .toByteArray(Charsets.UTF_8)
        if (!Core.concordSend(sid, req)) {
            inflight.remove(id)
            return false
        }
        return try {
            val reply = future.get(5L, TimeUnit.SECONDS)
            val state = reply.optJSONObject("result")
                ?.optJSONObject("snapshot")
                ?.optString("state")
            state == "running"
        } catch (_: Exception) {
            false
        } finally {
            inflight.remove(id)
            sendNotification("\$/cancel", JSONObject().put("id", id))
        }
    }

    @Synchronized
    fun validateProfile(homeDir: File, yamlFile: File) {
        ensureSession(homeDir)
        val res = callRpc(
            "config.validate",
            JSONObject().put("profile", JSONObject().put("path", yamlFile.absolutePath)),
        )
        val issues = res.optJSONArray("issues")
        if (issues != null && issues.length() > 0) {
            val first = issues.optJSONObject(0)
            val msg = first?.optString("message").orEmpty().trim()
            val line = first?.optInt("line", -1) ?: -1
            val col = first?.optInt("column", -1) ?: -1
            val loc = buildString {
                if (line > 0) {
                    append("第").append(line).append("行")
                    if (col > 0) append("第").append(col).append("列")
                    append(": ")
                }
            }
            error("Concord 配置预检失败（$loc${msg.ifEmpty { "配置不合法" }}）")
        }
    }

    @Synchronized
    fun applyAndStart(
        homeDir: File,
        yamlFile: File,
        protectFn: (Int) -> Boolean,
        resolveUidFn: (Int, String, String) -> Int,
        resolvePackageFn: (Int) -> String,
        dnsServers: List<String> = emptyList(),
    ) {
        ensureSession(homeDir)
        val okHost = Core.concordSetHost(object : ConcordHost {
            override fun protect(fd: Int): Boolean = runCatching { protectFn(fd) }.getOrDefault(false)
            override fun resolveUid(protocol: Int, source: String, target: String): Int =
                runCatching { resolveUidFn(protocol, source, target) }.getOrDefault(-1)
            override fun resolvePackage(uid: Int): String =
                runCatching { resolvePackageFn(uid) }.getOrDefault("")
        })
        check(okHost) { "注册 Concord VpnService.protect 宿主回调失败" }
        try {
            val whole = JSONObject().put("path", yamlFile.absolutePath)
            callRpc("config.apply", JSONObject().put("source", JSONObject().put("whole", whole)))
            if (dnsServers.isNotEmpty()) {
                runCatching { updateNetworkLocked(dnsServers, interfaceChanged = false) }
            }
            if (!engineRunning()) {
                callRpc("engine.start", JSONObject())
            }
            isRunning = true
        } catch (e: Exception) {
            runCatching {
                if (engineRunning()) callRpc("engine.stop", JSONObject(), timeoutSec = 5L)
            }
            runCatching { Core.concordSetHost(null) }
            isRunning = false
            throw e
        }
    }

    private fun updateNetworkLocked(dnsServers: List<String>, interfaceChanged: Boolean) {
        if (sessionId == 0L) return
        val params = JSONObject()
        if (dnsServers.isNotEmpty()) {
            val arr = JSONArray()
            dnsServers.forEach { arr.put(it) }
            params.put("dnsServers", arr)
        }
        if (interfaceChanged) {
            params.put("interfaceChanged", true)
        }
        if (params.length() > 0) {
            callRpc("network.update", params, timeoutSec = 5L)
        }
    }

    @Synchronized
    fun updateNetwork(dnsServers: List<String>, interfaceChanged: Boolean) {
        if (!isRunning || sessionId == 0L) return
        runCatching { updateNetworkLocked(dnsServers, interfaceChanged) }
            .onFailure { Log.w(TAG, "network.update failed: ${it.message}") }
    }

    @Synchronized
    fun selectProxy(group: String, proxy: String): Boolean {
        if (!isRunning || sessionId == 0L) return false
        callRpc("proxy.select", JSONObject().put("group", group).put("proxy", proxy), timeoutSec = 10L)
        return true
    }

    @Synchronized
    fun getProxyGroupsJson(): String {
        if (!isRunning || sessionId == 0L) return ""
        val res = callRpc("proxy.groups", JSONObject(), timeoutSec = 10L)
        return res.toString()
    }

    @Synchronized
    fun testDelay(proxy: String, url: String, timeoutMs: Int = 5000): Int {
        if (!isRunning || sessionId == 0L) return -1
        val params = JSONObject()
            .put("proxy", proxy)
            .put("timeout", timeoutMs.coerceIn(1000, 15000))
        if (url.isNotBlank()) {
            params.put("url", url)
        }
        val res = callRpc(
            "delay.test",
            params,
            timeoutSec = ((timeoutMs / 1000L) + 5L).coerceIn(6L, 20L),
        )
        val value = res.optInt("value", -1)
        return if (value > 0) value else -1
    }

    @Synchronized
    fun getMode(): String {
        if (!isRunning || sessionId == 0L) return ""
        val res = callRpc("config.general", JSONObject(), timeoutSec = 5L)
        return res.optString("mode", "").trim().lowercase()
    }

    @Synchronized
    fun getProvidersJson(): String {
        if (!isRunning || sessionId == 0L) return ""
        val res = callRpc("provider.list", JSONObject(), timeoutSec = 10L)
        return res.toString()
    }

    @Synchronized
    fun updateProvider(name: String): String {
        if (!isRunning || sessionId == 0L) return "请先启动 Concord VPN 后再更新远程提供者。"
        return runCatching {
            callRpc("provider.update", JSONObject().put("name", name), timeoutSec = 30L)
            ""
        }.getOrElse { it.message ?: "更新提供者失败" }
    }

    @Synchronized
    fun patchMode(mode: String): Boolean {
        if (!isRunning || sessionId == 0L) return false
        val normalized = mode.trim().lowercase()
        if (normalized !in listOf("rule", "global", "direct")) return false
        callRpc("config.patch", JSONObject().put("mode", normalized), timeoutSec = 5L)
        return true
    }

    @Synchronized
    fun stop() {
        if (sessionId != 0L) {
            runCatching {
                if (engineRunning()) {
                    callRpc("engine.stop", JSONObject(), timeoutSec = 5L)
                }
            }
            runCatching { Core.concordSetHost(null) }
        }
        isRunning = false
    }
}
