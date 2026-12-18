package com.appshub.bettbox.plugins

import android.os.Build
import android.system.Os
import android.system.OsConstants
import com.appshub.bettbox.BettboxApplication
import com.appshub.bettbox.core.Core
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.security.MessageDigest
import java.util.UUID
import kotlin.concurrent.thread

/** Only PackageManager-installed ARM64 executables are eligible. Never run profile paths. */
object PackagedBackend {
    const val DEFAULT = "mihomo"
    private val app get() = BettboxApplication.getAppContext()
    private val prefs get() = app.getSharedPreferences("vpn_backend", 0)
    private val dir get() = File(app.noBackupFilesDir, "backend").apply { mkdirs() }
    private val assets = mapOf(
        "sing-box" to ("libsingbox.so" to "d3f7a6f539f1991317f7be8947cecc2a36a868cd55c191df48eb367865df7c2a"),
        "xray-core" to ("libxray.so" to "dbfe83c136ebb58635f5ad4e21d1df077473aa6fc4bfa1b7ee193516d0af8255"),
        "mihomo-smart" to ("libsmart.so" to "8595b3f353444d58e33548d93b89c00e563504c8c2a486a0360b214c7d878e88")
    )
    private data class Plan(val kind: String, val file: File, val port: Int, val key: String)
    private var child: Process? = null
    private var current: Plan? = null
    @Volatile var selected = prefs.getString("kind", DEFAULT) ?: DEFAULT
        private set
    val external get() = selected != DEFAULT

    init {
        if (external) check(Core.setBackend(-1, ""))
    }

    private fun executable(kind: String): File {
        val (name, sha) = assets.getValue(kind)
        check(kind != "sing-box" || Os.sysconf(OsConstants._SC_PAGESIZE) == 4096L)
        val file = File(app.applicationInfo.nativeLibraryDir, name)
        check(file.canExecute())
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { input ->
            val buf = ByteArray(65536)
            while (true) {
                val n = input.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        check(md.digest().joinToString("") { "%02x".format(it) } == sha)
        return file
    }

    private fun alive(process: Process) = runCatching { process.exitValue() }.isFailure
    @Volatile private var recoveryFailed = false
    @Synchronized fun healthy() = !recoveryFailed && (!external || (current?.kind == selected && child?.let(::alive) == true))

    fun inventory(): Map<String, Any> = mapOf(
        "selected" to selected,
        "available" to assets.keys.filter { runCatching { executable(it) }.isSuccess },
        "hashes" to assets.mapValues { it.value.second },
        "sizes" to assets.mapValues { File(app.applicationInfo.nativeLibraryDir, it.value.first).length() },
        "installedAt" to File(app.applicationInfo.sourceDir).lastModified(),
        "running" to (com.appshub.bettbox.GlobalState.currentRunState == com.appshub.bettbox.RunState.START),
        "healthy" to VpnPlugin.ready
    )

    private fun sanitizeDiag(raw: String, maxLen: Int = 260): String {
        val cleaned = raw
            .replace(Regex("https?://\\S+"), "<url>")
            .replace(Regex("(?i)(password|secret|token|key|uuid)\\s*[:=]\\s*\\S+"), "$1=<redacted>")
            .replace(Regex("\\s+"), " ")
            .trim()
        return if (cleaned.length > maxLen) cleaned.take(maxLen) + "…" else cleaned
    }

    private fun isSummaryFailureLine(line: String): Boolean {
        val lower = line.lowercase()
        return lower.contains("configuration file") && lower.contains("test failed")
    }

    private fun spawn(plan: Plan, checkOnly: Boolean, diagOut: StringBuilder? = null): Pair<Process, Thread> {
        val path = plan.file.absolutePath
        val args = when (plan.kind) {
            "sing-box" -> listOf(if (checkOnly) "check" else "run", "-c", path)
            "xray-core" -> listOf("run") + (if (checkOnly) listOf("-test") else emptyList()) + listOf("-c", path)
            "mihomo-smart" -> listOf("-d", dir.absolutePath) + (if (checkOnly) listOf("-t") else emptyList()) + listOf("-f", path)
            else -> error("Unknown core")
        }
        val proc = ProcessBuilder(listOf(executable(plan.kind).absolutePath) + args)
            .directory(dir).redirectErrorStream(true).start()
        val reader = thread(isDaemon = true, name = "core-output") {
            // Drain stream; capture real error/fatal lines (ignoring bare "test failed" trailer).
            runCatching { proc.inputStream.bufferedReader().useLines { lines ->
                val errorLines = ArrayList<String>()
                var summaryLine = ""
                var lastLine = ""
                for (line in lines) {
                    if (diagOut != null && line.isNotBlank()) {
                        lastLine = line
                        if (isSummaryFailureLine(line)) {
                            summaryLine = line
                            continue
                        }
                        if (line.contains("error", ignoreCase = true) ||
                            line.contains("fatal", ignoreCase = true) ||
                            line.contains("panic", ignoreCase = true) ||
                            line.contains("invalid", ignoreCase = true) ||
                            line.contains("failed", ignoreCase = true)) {
                            if (!errorLines.contains(line) && errorLines.size < 3) errorLines.add(line)
                        }
                    }
                }
                if (diagOut != null) {
                    val chosen = when {
                        errorLines.isNotEmpty() -> errorLines.joinToString(" | ")
                        summaryLine.isNotEmpty() -> summaryLine
                        else -> lastLine
                    }
                    if (chosen.isNotEmpty()) synchronized(diagOut) { diagOut.append(sanitizeDiag(chosen)) }
                }
            } }
        }
        return proc to reader
    }

    private fun terminate(proc: Process) {
        proc.destroy()
        repeat(30) { if (!alive(proc)) return; Thread.sleep(40) }
        if (Build.VERSION.SDK_INT >= 26) proc.destroyForcibly() else proc.destroy()
        repeat(25) { if (!alive(proc)) return; Thread.sleep(40) }
        check(!alive(proc))
    }

    private fun copyTreeIfNewer(srcDir: File, dstDir: File, depth: Int = 0) {
        if (depth > 3 || !srcDir.isDirectory) return
        dstDir.mkdirs()
        val children = srcDir.listFiles() ?: return
        for (child in children) {
            val target = File(dstDir, child.name)
            if (child.isDirectory) {
                copyTreeIfNewer(child, target, depth + 1)
            } else if (child.isFile && child.length() in 1..(16 * 1024 * 1024)) {
                if (!target.exists() || target.length() != child.length() || target.lastModified() < child.lastModified()) {
                    runCatching { child.copyTo(target, overwrite = true) }
                }
            }
        }
    }

    private fun syncGeoAssets() {
        val sources = listOf(
            app.filesDir,
            File(app.filesDir.parentFile, "app_flutter"),
            File(app.filesDir, "profiles")
        )
        val names = listOf(
            "geoip.metadb", "GeoIP.dat", "GeoSite.dat", "ASN.mmdb",
            "Country.mmdb", "bundle.mrs", "Model.bin"
        )
        for (name in names) {
            val dst = File(dir, name)
            val src = sources.map { File(it, name) }.firstOrNull { it.isFile && it.length() > 0 } ?: continue
            if (!dst.exists() || dst.length() != src.length() || dst.lastModified() < src.lastModified()) {
                runCatching { src.copyTo(dst, overwrite = true) }
            }
        }
        for (sub in listOf("ruleset", "proxies", "providers", "profiles")) {
            val srcSub = sources.map { File(it, sub) }.firstOrNull { it.isDirectory } ?: continue
            copyTreeIfNewer(srcSub, File(dir, sub))
        }
    }

    private fun prepare(kind: String, source: String): Plan {
        if (kind == "mihomo-smart") syncGeoAssets()
        val key = UUID.randomUUID().toString()
        val port = ServerSocket().use {
            it.bind(InetSocketAddress("127.0.0.1", 0))
            it.localPort
        }
        val config = JSONObject(source)
        val user = JSONObject().put("username","vyn").put("password",key)
        when (kind) {
            "sing-box" -> config.put("inbounds", JSONArray().put(JSONObject()
                .put("type","socks").put("tag","mixed-in").put("listen","127.0.0.1")
                .put("listen_port",port).put("users",JSONArray().put(user))))
            "xray-core" -> {
                val account = JSONObject().put("user","vyn").put("pass",key)
                val settings = JSONObject().put("udp",true).put("auth","password")
                    .put("accounts",JSONArray().put(account))
                config.put("inbounds", JSONArray().put(JSONObject().put("protocol","socks")
                    .put("tag","socks-in").put("listen","127.0.0.1").put("port",port).put("settings",settings)))
            }
            "mihomo-smart" -> {
                for (drop in listOf(
                    "port", "mixed-port", "redir-port", "tproxy-port", "listeners", "tun",
                    "external-controller", "external-controller-tls", "external-controller-unix",
                    "external-controller-pipe", "external-ui", "external-ui-name", "external-ui-url",
                    "secret", "bind-address"
                )) {
                    config.remove(drop)
                }
                config.optJSONObject("dns")?.let { dns ->
                    dns.remove("listen")
                    if (dns.optString("enhanced-mode").equals("fake-ip", ignoreCase = true)) {
                        dns.remove("enhanced-mode")
                        dns.remove("fake-ip-range")
                        dns.remove("fake-ip-filter")
                        dns.remove("fake-ip-filter-mode")
                    }
                    if (dns.optBoolean("respect-rules", false)) {
                        val psns = dns.optJSONArray("proxy-server-nameserver")
                        if (psns == null || psns.length() == 0) {
                            val fallback = dns.optJSONArray("default-nameserver")
                                ?.takeIf { it.length() > 0 }
                                ?: dns.optJSONArray("nameserver")?.takeIf { it.length() > 0 }
                                ?: JSONArray().put("223.5.5.5").put("119.29.29.29")
                            dns.put("proxy-server-nameserver", fallback)
                        }
                    }
                }
                config.optJSONObject("ntp")?.put("write-to-system", false)
                val hasModelBin = File(dir, "Model.bin").let { it.isFile && it.length() > 0 }
                config.optJSONArray("proxy-groups")?.let { groups ->
                    for (i in 0 until groups.length()) {
                        val g = groups.optJSONObject(i) ?: continue
                        if (!hasModelBin && g.optString("type").equals("smart", ignoreCase = true) &&
                            g.optBoolean("uselightgbm", false)) {
                            g.put("uselightgbm", false)
                        }
                    }
                }
                config.put("geodata-mode", false)
                config.put("geo-auto-update", false)
                config.put("lgbm-auto-update", false)
                config.put("socks-port",port).put("allow-lan",false)
                    .put("authentication",JSONArray().put("vyn:$key"))
            }
            else -> error("Unknown core")
        }
        val file = File(dir, if (current?.file?.name == "a.json") "b.json" else "a.json")
        file.writeText(config.toString())
        val plan = Plan(kind, file, port, key)
        val diag = StringBuilder()
        val (proc, reader) = spawn(plan, true, diag)
        try {
            repeat(400) {
                if (!alive(proc)) {
                    val code = proc.exitValue()
                    if (code != 0) {
                        runCatching { reader.join(500) }
                        val detail = synchronized(diag) { diag.toString() }
                        error(if (detail.isNotEmpty()) "配置预检失败：$detail" else "配置预检失败（退出码 $code）")
                    }
                    return plan
                }
                Thread.sleep(50)
            }
            error("内核配置预检超时，请检查订阅规则集或网络状态")
        } finally { if (alive(proc)) terminate(proc) }
    }

    private fun authenticate(plan: Plan) = Socket().use { s ->
        s.connect(InetSocketAddress("127.0.0.1",plan.port), 300)
        s.soTimeout = 500
        val out = s.getOutputStream()
        val input = s.getInputStream()
        out.write(byteArrayOf(5,1,2))
        check(input.read() == 5 && input.read() == 2)
        out.write(byteArrayOf(1,3) + "vyn".toByteArray() + byteArrayOf(plan.key.length.toByte()) + plan.key.toByteArray())
        check(input.read() == 1 && input.read() == 0)
    }

    private fun launch(plan: Plan, retry: Boolean = true) {
        val (proc, _) = spawn(plan, false)
        child = proc
        repeat(150) {
            check(alive(proc)) { "内核进程启动后提前退出" }
            if (runCatching { authenticate(plan) }.isSuccess && alive(proc)) {
                check(Core.setBackend(plan.port,plan.key))
                current = plan
                thread(isDaemon = true, name = "core-monitor") {
                    proc.waitFor()
                    synchronized(this) {
                        if (child === proc) {
                            Core.setBackend(-1,"")
                            child = null
                            if (retry && com.appshub.bettbox.GlobalState.currentRunState == com.appshub.bettbox.RunState.START) {
                                if (runCatching { launch(plan, false) }.isSuccess) {
                                    ServicePlugin.appWarn("VynBox", "内核异常退出后已重新启动。")
                                    return@synchronized
                                }
                                stop()
                            }
                            ServicePlugin.appError("VynBox", "代理内核异常退出，已阻断转发。")
                            ServicePlugin.notifyBackendBlocked()
                        }
                    }
                }
                return
            }
            Thread.sleep(100)
        }
        error("内核启动后本机 SOCKS 握手超时")
    }

    @Synchronized fun stop() {
        if (external || child != null) check(Core.setBackend(-1,""))
        child?.let(::terminate)
        child = null
        current = null
    }

    @Synchronized fun start() {
        recoveryFailed = false
        if (!external) { check(Core.setBackend(0,"")); return }
        if (healthy()) return
        check(Core.setBackend(-1,""))
        val selectedFile = File(dir, "selected.json")
        check(selectedFile.isFile && selectedFile.length() > 0) { "Missing prepared backend config" }
        val plan = prepare(selected, selectedFile.readText())
        try { launch(plan) } catch (e: Exception) { stop(); throw e }
    }

    // Only the VPN owner may call this. Rollback uses the original working plan.
    @Synchronized fun select(kind: String, source: String, running: Boolean, rebind: () -> Unit) {
        check(running == (com.appshub.bettbox.GlobalState.currentRunState == com.appshub.bettbox.RunState.START))
        if (kind != DEFAULT && !running && source.isEmpty()) {
            // Allow pre-selecting a verified core while VPN is stopped and no profile is chosen yet.
            executable(kind)
            check(Core.setBackend(-1, ""))
            stop()
            File(dir, "selected.json").delete()
            selected = kind
            check(prefs.edit().putString("kind", kind).commit())
            recoveryFailed = false
            return
        }
        val next = if (kind == DEFAULT) null else {
            check(source.isNotEmpty()) { "Config required" }
            prepare(kind, source)
        }
        val old = selected
        val previous = current
        val changedOwner = (old == DEFAULT) != (kind == DEFAULT)
        val file = File(dir, "selected.json")
        val saved = if (file.exists()) file.readText() else null
        try {
            if (running) { check(Core.setBackend(-1,"")); stop() }
            selected = kind
            if (running && (changedOwner || recoveryFailed)) rebind()
            if (running && next != null) launch(next)
            if (!running && next != null) check(Core.setBackend(-1,""))
            if (next == null) check(Core.setBackend(0,""))
            File(dir, "next.tmp").also { it.writeText(source); check(it.renameTo(file)) }
            check(prefs.edit().putString("kind",kind).commit())
            recoveryFailed = false
        } catch (e: Exception) {
            selected = old
            try {
                if (running) check(Core.setBackend(-1,""))
                stop()
                if (saved != null) file.writeText(saved)
                check(prefs.edit().putString("kind",old).commit())
                if (running && (changedOwner || recoveryFailed)) rebind()
                if (running && old != DEFAULT) launch(requireNotNull(previous))
                if (old == DEFAULT) check(Core.setBackend(0,""))
                recoveryFailed = false
            } catch (failure: Exception) {
                recoveryFailed = true
                try {
                    Core.setBackend(-1,"")
                    stop()
                } finally {
                    ServicePlugin.notifyBackendBlocked()
                }
                throw failure
            }
            throw e
        }
    }
}
